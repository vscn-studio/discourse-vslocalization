# frozen_string_literal: true

module ::DiscourseVsLocalization
  class Project < ActiveRecord::Base
    self.table_name = "vsl_projects"
    belongs_to :creator, class_name: "User", optional: true
    has_many :entries
    normalizes :mod_id, with: ->(id) { id.strip.downcase }
    validates :version, format: { with: GithubExport::SEGMENT, message: ->(*) { I18n.t("vsl.invalid_version") } }, allow_nil: true
    validates :mod_id,
              format: {
                with: /\A[a-z][a-z0-9]{0,63}\z/,
                message: ->(*) { I18n.t("vsl.invalid_mod_id") }
              }
    validate do
      errors.add(:base, I18n.t("vsl.same_language")) if source_language == target_language
      errors.add(:version, I18n.t("vsl.version_locked")) if will_save_change_to_version? && version_in_database.present?
    end
    before_create { self.metadata = ModMetadata.from_library(mod_id) || metadata if metadata.blank? && !base_game? }
    after_create_commit :request_missing_metadata

    def self.editable_by?(user)
      !!(user && user.active? && !user.staged? && !user.suspended? && !user.silenced?)
    end

    def self.deletable_by?(user)
      editable_by?(user) &&
        (
          user.admin? ||
            user.in_any_groups?(SiteSetting.vslocalization_project_manager_groups_map)
        )
    end

    def keys_manageable_by?(user)
      Project.editable_by?(user) && (creator_id == user.id || Project.deletable_by?(user))
    end

    def base_game?
      mod_id == "game"
    end

    def summary
      request_missing_metadata
      display_metadata = base_game? ? {} : metadata.except("versions")
      display_metadata.delete("game_versions") if version && version != metadata["release"]
      {
        id: id,
        mod_id: mod_id,
        version: version,
        name: base_game? ? I18n.t("vsl.base_game") : (metadata["name"].presence || mod_id),
        metadata: display_metadata,
        source_language: source_language,
        target_language: target_language,
        import_state: import_state,
        total: total_count,
        translated: translated_count,
        confirmed: confirmed_count,
        progress: total_count.zero? ? 0 : confirmed_count * 100 / total_count,
        creator: creator&.username,
        updated_at: updated_at
      }
    end

    private

    def request_missing_metadata
      return if base_game?
      return if metadata["official_url"].present? && metadata["name"].present? &&
        metadata.key?("logo") && metadata.key?("author")
      # Coalesce page visits for older projects with missing data and unlisted mod IDs.
      if Discourse.redis.set("vsl:metadata:#{id}", "1", nx: true, ex: 1.hour.to_i)
        Jobs.enqueue(:vsl_fetch_mod_metadata, project_id: id)
      end
    end
  end
end
