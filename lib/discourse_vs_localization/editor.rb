# frozen_string_literal: true

module ::DiscourseVsLocalization
  class Editor
    class Conflict < StandardError
      attr_reader :entry
      def initialize(entry)
        @entry = entry
        super(I18n.t("vsl.conflict"))
      end
    end

    def initialize(project, user)
      @project = project
      @user = user
    end

    def create!(key:, source:, target:)
      @project.with_lock do
        key = key.strip
        prefixed = key.include?(":")
        key = "#{@project.mod_id}:#{key}" if key.present? && !prefixed
        if @project.entries.exists?(key: key)
          raise Discourse::InvalidParameters, I18n.t("vsl.duplicate_key")
        end
        entry = @project.entries.build(
          key: key, source: source, target: target, explicit_key_prefix: prefixed,
          included: @project.keys_manageable_by?(@user)
        )
        persist!(entry, {}, "create")
      end
    end

    def change!(entry_id, version:, source: nil, target: nil, confirm: false, restore: nil, action: nil, suggestion_id: nil)
      @project.with_lock do
        entry = @project.entries.included.find(entry_id)
        raise Conflict.new(entry) unless entry.version.to_s == version.to_s
        previous = entry.snapshot
        if restore
          entry.assign_attributes(entry.revisions.find_by!(version: restore).after.slice("source", "target", "confirmed"))
          action = "restore"
        else
          entry.assign_attributes(source: source, target: target)
          entry.confirmed = confirm if confirm || entry.changed?
          action ||= confirm ? "confirm" : "edit"
        end
        return entry unless entry.changed?
        if suggestion_id.present?
          suggestion = AiSuggestionUse.find_by!(id: suggestion_id, entry_id: entry.id, user_id: @user.id, revision_id: nil)
        end
        entry.version += 1
        persist!(entry, previous, action, suggestion)
      end
    end

    def set_included!(entry_id, version:, included:)
      raise Discourse::InvalidAccess unless @project.keys_manageable_by?(@user)
      @project.with_lock do
        entry = @project.entries.joins(:creation_revision).find(entry_id)
        return entry if entry.included? == included
        raise Conflict.new(entry) unless entry.version.to_s == version.to_s
        before = entry.snapshot.merge(included: entry.included?)
        entry.update!(included: included, repository_archived: false, version: entry.version + 1)
        entry.revisions.create!(
          user: @user, version: entry.version, action: included ? "include" : "exclude",
          before: before, after: entry.snapshot.merge(included: included)
        )
        delta = included ? 1 : -1
        @project.total_count += delta
        @project.translated_count += delta if entry.target.present?
        @project.confirmed_count += delta if entry.confirmed?
        @project.save!
        entry
      end
    end

    def bulk!(drafts, confirm:, reviewed_at:)
      @project.with_lock do
        active = @project.entries.included
        entries = active.where(id: drafts.map { |draft| draft[:id] }).index_by(&:id)
        saved = []
        conflicts = []
        unavailable = []
        confirmed = 0
        drafts.each do |draft|
          id = draft.fetch(:id)
          entry = entries[id]
          if !entry
            unavailable << id
          elsif entry.version.to_s != draft[:version].to_s
            conflicts << entry.payload
          else
            approve = confirm && draft[:target].present?
            result = change!(id, **draft.except(:id), confirm: approve)
            confirmed += 1 if approve && result.version != entry.version
            saved << id
          end
        end
        if confirm
          pending = active.where(confirmed: false, updated_at: ..reviewed_at)
            .where("target ~ '[^[:space:]]'").where.not(id: entries.keys)
          confirmed += confirm_pending!(pending)
        end
        { saved: saved, confirmed: confirmed, conflicts: conflicts, unavailable: unavailable }
      end
    end

    private

    # The project lock keeps the snapshots, entry versions and counters in the same transaction.
    def confirm_pending!(pending)
      now = Time.current
      count = 0
      pending.find_in_batches(batch_size: 250) do |entries|
        revisions = entries.map do |entry|
          before = entry.snapshot
          {
            entry_id: entry.id, user_id: @user.id, version: entry.version + 1, action: "confirm",
            translation_origin: "unlinked", before: before, after: before.merge("confirmed" => true),
            created_at: now
          }
        end
        count += @project.entries.where(id: entries.map(&:id)).update_all(
          confirmed: true, version: Arel.sql("version + 1"), updated_at: now
        )
        Revision.insert_all!(revisions)
      end
      @project.update!(confirmed_count: @project.confirmed_count + count) if count.positive?
      count
    end

    def persist!(entry, previous, action, suggestion = nil)
      entry.save!
      origin =
        if suggestion
          suggestion.origin_for(entry.target)
        elsif action == "ai"
          "batch"
        elsif action != "restore"
          "unlinked"
        end
      revision = entry.revisions.create!(
        user: @user,
        version: entry.version,
        action: action,
        translation_origin: origin,
        before: previous,
        after: entry.snapshot
      )
      suggestion.update!(revision: revision) if suggestion
      return entry unless entry.included?
      @project.total_count += 1 if previous.empty?
      @project.translated_count +=
        (entry.target.present? ? 1 : 0) - (previous["target"].present? ? 1 : 0)
      @project.confirmed_count += (entry.confirmed ? 1 : 0) - (previous["confirmed"] ? 1 : 0)
      @project.updated_at = Time.current
      @project.save!
      entry
    end
  end
end
