# frozen_string_literal: true

module ::DiscourseVsLocalization
  class AiBatch < ActiveRecord::Base
    self.table_name = "vsl_ai_batches"
    belongs_to :project
    belongs_to :user, optional: true
    has_many :pending_entries,
             class_name: "DiscourseVsLocalization::Entry",
             foreign_key: :ai_batch_id

    def self.start!(project, user)
      project.with_lock do
        last = find_by(project_id: project.id)
        next last if last&.state == "running"
        last&.destroy!
        batch = create!(project: project, user: user)
        candidates =
          project
            .entries
            .where(confirmed: false)
            .where("source ~ '[^[:space:]]' AND target !~ '[^[:space:]]'")
        count = candidates.update_all(ai_batch_id: batch.id)
        batch.update!(total: count, state: count.zero? ? "completed" : "running")
        batch.enqueue_next
        batch
      end
    end

    def payload
      slice(:id, :state, :total, :translated, :skipped, :failed)
    end

    def enqueue_next
      entry_id = pending_entries.order(:id).pick(:id)
      Jobs.enqueue(:vsl_translate_entry, batch_id: id, entry_id: entry_id) if entry_id
    end

    def process!(entry)
      unless available?
        update!(state: "stopped")
        return
      end
      suggestion = nil
      failed = false
      if entry.source.present? && entry.target.blank? && !entry.confirmed?
        begin
          suggestion = AiSuggestion.generate(project, entry, entry.source, entry.target, user)
        rescue AiSuggestion::Unavailable
          failed = true
        end
      end

      project.with_lock do
        # Keep the model call outside the edit lock. A collaborator may have edited this key meanwhile.
        current = pending_entries.find_by(id: entry.id)
        next unless current && state == "running"
        unless available?
          update!(state: "stopped")
          next
        end
        outcome =
          if current.version != entry.version
            :skipped
          elsif failed
            :failed
          elsif suggestion
            Editor.new(project, user).change!(
              entry.id,
              version: entry.version,
              source: entry.source,
              target: suggestion,
              action: "ai"
            )
            :translated
          else
            :skipped
          end
        current.update_column(:ai_batch_id, nil)
        self[outcome] += 1
        self.state = "completed" if translated + skipped + self.failed == total
        save!
        enqueue_next
      end
    end

    private

    def available?
      SiteSetting.vslocalization_enabled && AiSuggestion.enabled? &&
        Project.editable_by?(User.find_by(id: user_id))
    end
  end
end
