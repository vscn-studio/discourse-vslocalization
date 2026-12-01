# frozen_string_literal: true

module ::DiscourseVsLocalization
  class RepositorySyncsController < BaseController
    before_action :ensure_editor
    before_action { raise Discourse::InvalidAccess unless RepositorySync.enabled? }

    def show
      link = RepositoryBinding.find_by(project_id: project.id)
      status = {
        can_configure: current_user.admin?, bound: link.present?, directory: link&.directory || project.mod_id,
        version: project.version,
        hour: SiteSetting.vslocalization_repository_push_hour_utc, items: [], page: 1, pages: 1
      }
      if link
        status.merge!(path: link.language_path("zh-cn"), last_read_at: link.last_read_at,
                      last_push_commit: link.last_push_commit, missing: link.missing?)
        if link.conflicts.any?
          entries = RepositoryBinding.conflicted_entries(project).order(:key)
          merge = RepositoryMerge.new(link)
          page = paginate(entries) { |entry| link.conflicts[entry.key].keys.map { |f| merge.conflict_row(entry, f) } }
          status.merge!(page.merge(items: page[:items].flatten))
        end
      end
      error = link&.last_error || PluginStore.get(PLUGIN_NAME, RepositorySync::ERROR)
      if error
        details = error.is_a?(Hash) ? error : { "code" => error }
        status[:error] = I18n.t("vsl.repository_errors.#{details.fetch("code")}", resource: details["resource"])
      end
      render json: status
    end

    def configure
      raise Discourse::InvalidAccess unless current_user.admin?
      locked = RepositoryBinding.exclusive do
        project.with_lock do
          link = RepositoryBinding.find_by(project_id: project.id)
          if request.delete?
            link&.destroy!
          else
            directory = project.base_game? ? "game" : params.require(:directory)
            version = params.require(:version)
            project.update!(version: version) if project.version.nil?
            unless link && link.directory == directory && link.version == version
              link&.destroy!
              RepositoryBinding.create!(project: project, directory: directory, version: version)
            end
          end
        end
      end
      return render json: { errors: [I18n.t("vsl.repository_errors.busy")] }, status: :conflict unless locked
      head :no_content
    rescue ActiveRecord::RecordInvalid => e
      render json: { errors: e.record.errors.full_messages }, status: :unprocessable_entity
    rescue ActiveRecord::RecordNotUnique
      render json: { errors: [I18n.t("vsl.duplicate_mod")] }, status: :conflict
    end

    def resolve
      link = RepositoryBinding.find_by!(project_id: project.id)
      RepositoryMerge.new(link).resolve!(
        params.require(:key), params.require(:field), params.require(:choice), params.require(:token), current_user
      )
      head :no_content
    rescue GithubFork::Error
      render json: { errors: [I18n.t("vsl.github_errors.stale")] }, status: :conflict
    end

    def push
      raise Discourse::InvalidAccess unless current_user.admin?
      id = project.id
      RateLimiter.new(current_user, "vsl-push-version", 10, 1.minute).performed!
      hijack do
        result = RepositorySync.new.run(project_id: id) || { error: "disabled" }
        if result[:error]
          render json: { errors: [I18n.t("vsl.repository_errors.#{result[:error]}", resource: result[:resource])] },
                 status: :conflict
        else
          render json: result
        end
      end
    end
  end
end
