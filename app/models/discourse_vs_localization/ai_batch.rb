# frozen_string_literal: true

module ::DiscourseVsLocalization
  class AiBatch < ActiveRecord::Base
    self.table_name = "vsl_ai_batches"
    belongs_to :project
    belongs_to :user, optional: true
    has_many :pending_entries,
             class_name: "DiscourseVsLocalization::Entry",
             foreign_key: :ai_batch_id

    QUEUE_GRACE = 5.seconds
    LEASE_DURATION = (AiSuggestion::REQUEST_TIMEOUT + 30).seconds

    def self.start!(project, user)
      batch =
        project.with_lock do
          last = find_by(project_id: project.id)
          return last if last&.state == "running"
          last&.destroy!
          batch = create!(project: project, user: user)
          candidates =
            project
              .entries
              .where(confirmed: false)
              .where("source ~ '[^[:space:]]' AND target !~ '[^[:space:]]'")
          count = candidates.update_all(ai_batch_id: batch.id)
          batch.update!(total: count, state: count.zero? ? "completed" : "running")
          batch
        end
      batch.enqueue_next
      batch
    end

    def payload(viewer)
      slice(:id, :state, :total, :translated, :skipped, :failed).merge(
        phase: state == "running" ? (claimed? ? "translating" : "queued") : state,
        can_recover: recoverable? && Project.editable_by?(viewer) && viewer.id == user_id,
        can_stop: state == "running" && stoppable_by?(viewer),
        error: last_error && I18n.t("vsl.ai_errors.#{last_error}")
      )
    end

    def stop!(viewer)
      raise Discourse::InvalidAccess unless stoppable_by?(viewer)
      project.with_lock do
        lock!
        if state == "running"
          update!(state: "cancelled", claim_token: nil, claim_until: nil, last_error: nil)
          pending_entries.update_all(ai_batch_id: nil)
        end
      end
    end

    def enqueue_next
      return unless state == "running"
      entry_id = next_entry_id
      Jobs.enqueue(:vsl_translate_entry, batch_id: id, entry_id: entry_id) if entry_id
    rescue StandardError => error
      # A workspace visit or the scheduled job can resume the pending entry.
      Rails.logger.warn("VS localization could not enqueue batch #{id} (#{error.class})")
    end

    def recover!
      entry_id =
        with_lock do
          next unless recoverable?
          # Reserve one deferred callback. Sidekiq can still claim the entry while it is queued.
          update!(claim_token: nil, claim_until: LEASE_DURATION.from_now)
          next_entry_id
        end
      return unless entry_id
      batch_id = id
      Scheduler::Defer.later("VS localization translation", force: false, current_user: user_id) do
        AiBatch.find_by(id: batch_id)&.process!(entry_id)
      end
    rescue WorkQueue::WorkQueueFull
      # The reservation expires, and Sidekiq remains eligible to run this entry.
      raise AiSuggestion::Unavailable, "busy"
    end

    def process!(entry_id)
      token = SecureRandom.uuid
      entry =
        with_lock do
          next unless state == "running" && !claimed?
          pending = pending_entries.find_by(id: entry_id)
          update!(claim_token: token, claim_until: LEASE_DURATION.from_now) if pending
          pending
        end
      return unless entry
      suggestion = nil
      error_code = nil
      begin
        reason = unavailable_reason
        raise AiSuggestion::Unavailable, reason if reason
        if entry.source.present? && entry.target.blank? && !entry.confirmed?
          suggestion = AiSuggestion.generate(project, entry, entry.source, entry.target, user, usage: :batch)
        end
      rescue AiSuggestion::Unavailable => error
        error_code = error.code
      end
      enqueue_next if finish!(entry, token, suggestion, error_code)
    rescue ActiveRecord::RecordNotFound
      stop_worker!(token) if AiBatch.exists?(id)
    rescue StandardError => error
      Rails.logger.warn(
        "VS localization batch #{id} could not process entry #{entry_id} (#{error.class})"
      )
      stop_worker!(token)
    end

    private

    def finish!(entry, token, suggestion, error_code)
      project.with_lock do
        lock!
        next unless state == "running" && claim_token == token && claimed?
        self.claim_token = self.claim_until = nil
        reason = unavailable_reason
        if reason || error_code == "unavailable"
          update!(state: "stopped", last_error: reason || error_code)
          next false
        end
        current = pending_entries.find(entry.id)
        if current.version != entry.version
          self.skipped += 1
        elsif error_code
          self.last_error = error_code
          self.failed += 1
          self.state = "stopped" unless error_code == "response"
        elsif suggestion
          Editor.new(project, user).change!(
            entry.id,
            version: entry.version,
            source: entry.source,
            target: suggestion,
            action: "ai"
          )
          self.translated += 1
        else
          self.skipped += 1
        end
        current.update_column(:ai_batch_id, nil)
        self.state = "completed" if state == "running" && translated + skipped + failed >= total
        save!
        state == "running"
      end
    end

    def stop_worker!(token)
      AiBatch.where(id: id, state: "running", claim_token: token).update_all(
        state: "stopped",
        claim_token: nil,
        claim_until: nil,
        last_error: "worker",
        updated_at: Time.current
      )
    end

    def next_entry_id
      pending_entries.order(:id).pick(:id)
    end

    def claimed?
      claim_token.present? && claim_until&.future?
    end

    def recoverable?
      state == "running" && !claim_until&.future? && updated_at <= QUEUE_GRACE.ago
    end

    def stoppable_by?(viewer)
      Project.editable_by?(viewer) && (viewer.id == user_id || viewer.admin?)
    end

    def unavailable_reason
      owner = User.find_by(id: user_id)
      return "unavailable" unless SiteSetting.vslocalization_enabled && Project.editable_by?(owner)
      AiSuggestion.unavailable_reason(owner, usage: :batch)
    end
  end
end
