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
        key = "#{@project.mod_id}:#{key}" if key.present? && !key.include?(":")
        if @project.entries.exists?(key: key)
          raise Discourse::InvalidParameters, I18n.t("vsl.duplicate_key")
        end
        entry = @project.entries.build(key: key, source: source, target: target)
        persist!(entry, {}, "create")
      end
    end

    def change!(entry_id, version:, source: nil, target: nil, confirm: false, restore: nil, action: nil, suggestion_id: nil)
      @project.with_lock do
        entry = @project.entries.find(entry_id)
        raise Conflict.new(entry) unless entry.version.to_s == version.to_s
        previous = entry.snapshot
        if restore
          entry.assign_attributes(entry.revisions.find_by!(version: restore).after)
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

    private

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
