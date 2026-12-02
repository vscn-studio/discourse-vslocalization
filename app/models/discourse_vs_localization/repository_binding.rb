# frozen_string_literal: true

module ::DiscourseVsLocalization
  class RepositoryBinding < ActiveRecord::Base
    self.table_name = "vsl_repository_bindings"
    belongs_to :project
    validates :directory, :version, format: { with: GithubExport::SEGMENT }
    validate do
      errors.add(:base, I18n.t("vsl.github_errors.language")) unless project&.target_language == "zh-cn"
      errors.add(:version, I18n.t("vsl.version_locked")) unless project&.version == version
    end

    def asset_path
      root = project.base_game? ? "projects/game/#{version}/assets" : "projects/assets/#{directory}/#{version}"
      "#{root}/#{project.mod_id}"
    end

    def language_path(locale)
      "#{asset_path}/lang/#{locale}.json"
    end

    def self.conflicted_entries(project)
      keys = where(project_id: project.id).select("jsonb_object_keys(conflicts)")
      project.entries.included.where(key: keys)
    end

    def record_error!(code)
      # A rolled-back pull can leave unsaved conflict data on this instance.
      self.class.where(id: id).update_all(last_error: code, updated_at: Time.current)
    end

    # This database-scoped lock survives slow initial imports and is released if the worker dies.
    # Editors keep using the normal, short project transactions.
    def self.exclusive
      connection_pool.with_connection do |db|
        key = "hashtextextended('discourse-vslocalization:repository', 0)"
        return false unless db.select_value("SELECT pg_try_advisory_lock(#{key})")
        begin
          yield
          true
        ensure
          db.select_value("SELECT pg_advisory_unlock(#{key})")
        end
      end
    end
  end
end
