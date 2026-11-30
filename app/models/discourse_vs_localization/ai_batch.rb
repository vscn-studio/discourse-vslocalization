# frozen_string_literal: true

module ::DiscourseVsLocalization
  class AiBatch < ActiveRecord::Base
    self.table_name = "vsl_ai_batches"
    belongs_to :project
    belongs_to :user, optional: true
    has_many :parts, class_name: "DiscourseVsLocalization::AiBatchPart"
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
          AiBatchPart.partition!(batch, SiteSetting.vslocalization_ai_bulk_concurrency) if count > 1
          batch
        end
      batch.enqueue_next
      batch
    end

    def payload(viewer)
      workers = state == "running" ? active_parts : []
      phase = state == "running" ? "queued" : state
      phase = "translating" if workers.any? { |part| claimed?(part) }
      slice(:id, :state, :total, :translated, :skipped, :failed).merge(
        phase: phase,
        can_recover: Project.editable_by?(viewer) && viewer.id == user_id && workers.any? { |part| recoverable?(part) },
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

    def enqueue_next(stalled_only: false)
      return unless state == "running"
      active_parts.each do |part|
        next if stalled_only && !recoverable?(part)
        enqueue_entry(*job_args(part))
      end
    end

    def recover!
      work =
        with_lock do
          next unless state == "running"
          part = active_parts.find { |candidate| recoverable?(candidate) }
          next unless part
          # Sidekiq can still acquire the same work while the callback is queued.
          part.update!(claim_token: nil, claim_until: LEASE_DURATION.from_now)
          job_args(part)
        end
      return unless work
      batch_id = id
      Scheduler::Defer.later("VS localization translation", force: false, current_user: user_id) do
        AiBatch.find_by(id: batch_id)&.process!(*work)
      end
    rescue WorkQueue::WorkQueueFull
      # The reservation expires, and Sidekiq remains eligible to run this entry.
      raise AiSuggestion::Unavailable, "busy"
    end

    def process!(entry_id, part_id = nil)
      token = SecureRandom.uuid
      entries = claim_entries(entry_id, token, part_id)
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
      next_id = finish!(entries, token, part_id, suggestions, error_code)
      enqueue_entry(next_id, part_id) if next_id
    rescue ActiveRecord::RecordNotFound
      stop_worker!(part_id, token) if AiBatch.exists?(id)
    rescue StandardError => error
      Rails.logger.warn(
        "VS localization batch #{id} could not process entry #{entry_id} (#{error.class})"
      )
      stop_worker!(part_id, token)
    end

    private

    # Unpartitioned batches, including ones started before the upgrade, use the original batch lease.
    def active_parts
      ranges = parts.order(:id).to_a
      ranges.empty? ? [self] : ranges.select(&:next_entry_id)
    end

    def work_part(part_id)
      return parts.find_by(id: part_id) if part_id
      self unless parts.exists?
    end

    def entries_for(part)
      return pending_entries if part.equal?(self)
      pending_entries.where(id: part.next_entry_id..part.last_entry_id)
    end

    def job_args(part)
      return [pending_entries.order(:id).pick(:id), nil] if part.equal?(self)
      [part.next_entry_id, part.id]
    end

    def enqueue_entry(entry_id, part_id)
      return unless entry_id
      # Old workers can continue serial batches but cannot acquire a parallel part.
      args = part_id ? { part_id: part_id, part_start_id: entry_id } : { entry_id: entry_id }
      Jobs.enqueue(:vsl_translate_entry, args.merge(batch_id: id))
    rescue StandardError => error
      Rails.logger.warn("VS localization could not enqueue batch #{id} (#{error.class})")
    end

    def claim_entries(entry_id, token, part_id)
      with_lock do
        next unless state == "running"
        part = work_part(part_id)
        next unless part && !claimed?(part)
        next if part_id && part.next_entry_id != entry_id.to_i
        limit = entry_id.to_i <= part.single_entry_until_id.to_i ? 1 : MAX_ENTRIES_PER_REQUEST
        candidates = entries_for(part).order(:id).limit(limit).to_a
        next unless candidates.first && candidates.first.id == entry_id.to_i

        bytes = 0
        entries = candidates.take_while do |entry|
          bytes += entry.key.bytesize + entry.source.bytesize
          entry == candidates.first || bytes <= MAX_TEXT_BYTES_PER_REQUEST
        end
        part.update!(claim_token: token, claim_until: LEASE_DURATION.from_now)
        entries
      end
    end

    def finish!(entries, token, part_id, suggestions, error_code)
      project.with_lock do
        lock!
        next unless state == "running"
        part = work_part(part_id)
        next unless part && part.claim_token == token && claimed?(part)
        part.claim_token = part.claim_until = nil
        reason = unavailable_reason
        if reason || error_code == "unavailable"
          update!(state: "stopped", last_error: reason || error_code)
          next
        end
        record_results!(part, entries, suggestions, error_code)
        self.state = "completed" if state == "running" && translated + skipped + failed >= total
        save!
        next_id = entries_for(part).order(:id).pick(:id) if state == "running"
        part.update!(next_entry_id: next_id) if part_id
        next_id
      end
    end

    def record_results!(part, entries, suggestions, error_code)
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
        drafts, missing = ready.partition { |entry| suggestions.key?(entry.id) }
        save_drafts!(drafts, suggestions) if drafts.any?
        if missing.any? && grouped
          part.single_entry_until_id = entries.last.id
        elsif missing.any?
          self.failed += missing.size
          self.last_error = "response"
          done_ids.concat(missing.map(&:id))
        end
      end
      pending_entries.where(id: done_ids).update_all(ai_batch_id: nil) if done_ids.any?
    end

    # The project lock covers the version check, the drafts, their revisions and both counters.
    def save_drafts!(entries, suggestions)
      now = Time.current
      targets = suggestions.slice(*entries.map(&:id))
      pending_entries.where(id: targets.keys).update_all(
        [
          "target = (?::jsonb ->> id::text), version = version + 1, updated_at = ?, ai_batch_id = NULL",
          targets.to_json,
          now
        ]
      )
      Revision.insert_all!(
        entries.map do |entry|
          before = entry.snapshot
          {
            entry_id: entry.id,
            user_id: user_id,
            version: entry.version + 1,
            action: "ai",
            translation_origin: "batch",
            before: before,
            after: before.merge("target" => targets.fetch(entry.id)),
            created_at: now
          }
        end
      )
      project.update!(translated_count: project.translated_count + entries.size)
      self.translated += entries.size
    end

    def stop_worker!(part_id, token)
      with_lock do
        part = work_part(part_id)
        if state == "running" && part && part.claim_token == token
          update!(state: "stopped", claim_token: nil, claim_until: nil, last_error: "worker")
        end
      end
    rescue ActiveRecord::RecordNotFound
      # The project or the stopped batch was deleted.
    end

    def claimed?(part)
      part.claim_token.present? && part.claim_until&.future?
    end

    def recoverable?(part)
      !part.claim_until&.future? && part.updated_at <= QUEUE_GRACE.ago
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
