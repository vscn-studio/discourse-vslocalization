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
    MAX_ENTRIES_PER_REQUEST = 24
    MAX_TEXT_BYTES_PER_REQUEST = 4.kilobytes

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
              .included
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
      entries = claim_entries(entry_id, token)
      return unless entries
      suggestions = {}
      error_code = nil
      begin
        reason = unavailable_reason
        raise AiSuggestion::Unavailable, reason if reason
        suggestions = AiSuggestion.generate_batch(project, entries.select(&:needs_translation?), user)
      rescue AiSuggestion::Unavailable => error
        error_code = error.code
      end
      enqueue_next if finish!(entries, token, suggestions, error_code)
    rescue ActiveRecord::RecordNotFound
      stop_worker!(token) if AiBatch.exists?(id)
    rescue StandardError => error
      Rails.logger.warn(
        "VS localization batch #{id} could not process entry #{entry_id} (#{error.class})"
      )
      stop_worker!(token)
    end

    private

    def claim_entries(entry_id, token)
      with_lock do
        next unless state == "running" && !claimed?
        limit = entry_id.to_i <= single_entry_until_id.to_i ? 1 : MAX_ENTRIES_PER_REQUEST
        candidates = pending_entries.order(:id).limit(limit).to_a
        next unless candidates.first && candidates.first.id == entry_id.to_i

        bytes = 0
        entries = candidates.take_while do |entry|
          bytes += entry.key.bytesize + entry.source.bytesize
          entry == candidates.first || bytes <= MAX_TEXT_BYTES_PER_REQUEST
        end
        update!(claim_token: token, claim_until: LEASE_DURATION.from_now)
        entries
      end
    end

    def finish!(entries, token, suggestions, error_code)
      project.with_lock do
        lock!
        next unless state == "running" && claim_token == token && claimed?
        self.claim_token = self.claim_until = nil
        reason = unavailable_reason
        if reason || error_code == "unavailable"
          update!(state: "stopped", last_error: reason || error_code)
          next false
        end
        record_results!(entries, suggestions, error_code)
        self.state = "completed" if state == "running" && translated + skipped + failed >= total
        save!
        state == "running"
      end
    end

    def record_results!(entries, suggestions, error_code)
      versions = pending_entries.where(id: entries.map(&:id)).pluck(:id, :version).to_h
      ready, skipped_entries = entries.partition do |entry|
        entry.needs_translation? && versions[entry.id] == entry.version
      end
      self.skipped += skipped_entries.size
      done_ids = skipped_entries.map(&:id)
      if error_code && error_code != "response"
        self.state = "stopped"
        self.last_error = error_code
        if ready.any?
          self.failed += 1
          done_ids << ready.first.id
        end
      else
        grouped = entries.count(&:needs_translation?) > 1
        editor = Editor.new(project, user)
        ready.each do |entry|
          if (target = suggestions[entry.id])
            editor.change!(
              entry.id, version: entry.version, source: entry.source, target: target, action: "ai"
            )
            self.translated += 1
          elsif grouped
            # Keep unresolved entries pending for individual requests, including after recovery.
            self.single_entry_until_id = entries.last.id
            next
          else
            self.failed += 1
            self.last_error = "response"
          end
          done_ids << entry.id
        end
      end
      pending_entries.where(id: done_ids).update_all(ai_batch_id: nil)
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
