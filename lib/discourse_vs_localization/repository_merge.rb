# frozen_string_literal: true

module ::DiscourseVsLocalization
  class RepositoryMerge
    FIELDS = %w[source target].freeze
    UPDATE_COLUMNS = %i[source target confirmed included repository_archived explicit_key_prefix version updated_at].freeze

    def initialize(binding)
      @binding = binding
      @project = binding.project
    end

    # Diff immutable Git blobs outside the project lock. Only changed keys need a database lookup.
    def pull!(repo, head, source_sha, target_sha)
      changes = {}
      FIELDS.zip([source_sha, target_sha]).each do |field, sha|
        previous = @binding.public_send("#{field}_blob")
        next if sha == previous
        old = dictionary(repo.text(previous))
        current = dictionary(repo.text(sha))
        (old.keys | current.keys).each do |key|
          base = old.dig(key, 0).to_s
          remote = current.dig(key, 0).to_s
          next if base == remote
          (changes[key] ||= {})[field] = [base, remote, current.dig(key, 1)]
        end
      end
      @project.with_lock do
        @binding.lock!
        changes.each_slice(250) { |batch| merge_batch(batch) }
        @project.import_state = "ready" if changes.any?
        @project.save! if @project.changed?
        missing = !source_sha && !target_sha && (@binding.missing? || @binding.source_blob || @binding.target_blob)
        @binding.update!(
          source_blob: source_sha, target_blob: target_sha, last_read_commit: head,
          last_read_at: Time.current, missing: !!missing, last_error: nil
        )
      end
    end

    def outbound(text)
      values = text ? LanguageFile.parse(text) : {}
      confirmed = @project.entries.included.where(confirmed: true)
      rows = confirmed.order(:key).pluck(:key, :target, :explicit_key_prefix)
      if text.nil? && @project.base_game? && rows.any? &&
           (rows.size != @project.entries.included.count || rows.any? { |key, _, _| @binding.conflicts.key?(key) })
        raise GithubFork::Error, "game_snapshot"
      end
      # Some shipped dictionaries contain both "item" and "mod:item" with different values.
      # Edit the spelling that supplied the workspace value, leaving earlier aliases intact.
      spellings = {}
      values.each do |stored, value|
        next unless value.is_a?(String) && value.present?
        spellings[LanguageFile.key(@project.mod_id, stored)] = stored
      end
      changed = false
      rows.each do |key, target, prefixed|
        next if @binding.conflicts.key?(key)
        stored = spellings[key] || LanguageFile.stored_key(@project.mod_id, key, prefixed)
        next if values[stored] == target
        values[stored] = target
        changed = true
      end
      LanguageFile.dump(values, text) if changed
    end

    def contributors
      entries = @project.entries.included.where(confirmed: true).where.not(key: @binding.conflicts.keys)
      Revision.joins(:user).where(entry_id: entries.select(:id), action: %w[create edit ai confirm])
        .where("users.id > 0")
        .where("vsl_revisions.after->>'target' ~ '[^[:space:]]'")
        .where("action = 'confirm' OR vsl_revisions.after->>'target' IS DISTINCT FROM vsl_revisions.before->>'target'")
        .distinct.order("users.username").pluck("users.username", "users.username_lower").map do |name, login|
          [name, "#{Discourse.base_url}/u/#{UrlHelper.encode_component(login)}"]
        end
    end

    def conflict_row(entry, field)
      pair = @binding.conflicts.dig(entry.key, field)
      return unless pair
      token = Digest::SHA256.hexdigest([@binding.id, entry.key, entry.version, field, pair].to_json)
      { key: entry.key, field: field, local: entry[field], base: pair.first, remote: pair.last, token: token }
    end

    def resolve!(key, field, choice, token, user)
      raise Discourse::InvalidParameters unless FIELDS.include?(field) && %w[local remote].include?(choice)
      @project.with_lock do
        @binding.lock!
        entry = @project.entries.included.find_by!(key: key)
        row = conflict_row(entry, field)
        raise GithubFork::Error, "stale" unless row && row[:token] == token
        before = snapshot(entry)
        clear_conflict(key, field)
        if choice == "remote"
          entry[field] = row[:remote]
          entry.confirmed = field == "target" && entry.target.present? && !@binding.conflicts.key?(key)
          archive_empty(entry, before)
        end
        save_changes([[entry, before]], "repository_resolve", user.id)
        @project.save!
        @binding.save!
      end
    end

    private

    def dictionary(text)
      return {} unless text
      LanguageFile.parse(text).each_with_object({}) do |(stored, value), result|
        raise JSON::ParserError unless stored.valid_encoding? && !stored.include?("\0")
        raise JSON::ParserError if value.is_a?(String) && (!value.valid_encoding? || value.include?("\0"))
        next if stored.blank? || !value.is_a?(String) || value.blank?
        result[LanguageFile.key(@project.mod_id, stored)] = [value, stored.include?(":")]
      end
    end

    def merge_batch(batch)
      existing = @project.entries.where(key: batch.map(&:first)).index_by(&:key)
      changed = []
      batch.each do |key, fields|
        entry = existing[key] || Entry.new(project: @project, key: key)
        before = snapshot(entry)
        if entry.repository_archived?
          entry.assign_attributes(source: "", target: "", included: true, repository_archived: false)
        end
        fields.each do |field, (base, remote, prefixed)|
          entry.explicit_key_prefix = true if prefixed
          local = entry[field]
          conflict = @binding.conflicts.dig(key, field)
          ancestor = conflict ? conflict.first : base
          # Keep pending user additions untouched and surface any remote difference upon inclusion.
          if local == remote || (entry.included? && local == ancestor)
            clear_conflict(key, field)
            next unless entry.included?
            entry[field] = remote
            if field == "target"
              entry.confirmed = remote.present? && !@binding.conflicts.key?(key)
            elsif local != remote
              entry.confirmed = false
            end
          elsif remote == ancestor
            clear_conflict(key, field)
          else
            (@binding.conflicts[key] ||= {})[field] = [ancestor, remote]
          end
        end
        next if entry.new_record? && entry.source.blank? && entry.target.blank?
        archive_empty(entry, before)
        changed << [entry, before] if entry.new_record? || entry.changed?
      end
      save_changes(changed, "repository_sync", Discourse::SYSTEM_USER_ID)
    end

    def clear_conflict(key, field)
      fields = @binding.conflicts[key]
      return unless fields
      fields.delete(field)
      @binding.conflicts.delete(key) if fields.empty?
    end

    def archive_empty(entry, before)
      return if entry.source.present? || entry.target.present?
      entry.assign_attributes(before.slice("source", "target"))
      entry.assign_attributes(included: false, confirmed: false, repository_archived: true)
    end

    def snapshot(entry)
      entry.persisted? ? entry.snapshot.merge("included" => entry.included?) : {}
    end

    def save_changes(changes, action, user_id)
      now = Time.current
      attributes = []
      revisions = {}
      changes.each do |entry, before|
        entry.version += 1 if entry.persisted?
        entry.validate!
        after = entry.snapshot.merge("included" => entry.included?)
        [[before, -1], [after, 1]].each do |state, delta|
          next unless state["included"]
          @project.total_count += delta
          @project.translated_count += delta if state["target"].present?
          @project.confirmed_count += delta if state["confirmed"]
        end
        attributes << after.merge(
          project_id: @project.id, key: entry.key, version: entry.version,
          explicit_key_prefix: entry.explicit_key_prefix, repository_archived: entry.repository_archived,
          created_at: entry.created_at || now, updated_at: now
        )
        revisions[entry.key] = { user_id: user_id, action: action, version: entry.version,
                                 before: before, after: after, created_at: now }
      end
      Entry.write_with_revisions!(attributes, revisions, update_only: UPDATE_COLUMNS)
      @project.updated_at = now if changes.any?
    end
  end
end
