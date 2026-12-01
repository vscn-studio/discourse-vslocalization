# frozen_string_literal: true

module ::DiscourseVsLocalization
  class GithubPrsController < BaseController
    before_action :ensure_editor

    def show
      render json: GithubFork.new(current_user).settings.merge(
        directory: RepositoryBinding.find_by(project_id: project.id)&.directory || project.mod_id, version: project.version
      )
    end

    def verify
      with_fork do |fork|
        fork.remember!
        { fork: fork.name }
      end
    end

    def preview
      publish_export { |export| export.preview }
    end

    def publish
      digest = params.require(:digest)
      publish_export { |export| export.publish!(digest) }
    end

    private

    def publish_export
      record = project
      options = { directory: params[:directory], version: params[:version], authors: params.fetch(:authors, "") }
      with_fork { |fork| yield GithubExport.new(record, fork, **options) }
    end

    def with_fork(&operation)
      project
      RateLimiter.new(current_user, "vsl-github-pr", 30, 1.minute).performed!
      fork = GithubFork.new(current_user)
      owner, repository = params[:owner], params[:repository]
      hijack do
        begin
          render json: operation.call(fork.connect!(owner, repository))
        rescue GithubFork::Error => error
          status =
            case error.code
            when "login", "owner", "permission" then :forbidden
            when "stale", "branch" then :conflict
            else :unprocessable_entity
            end
          github_error(error.code, status)
        rescue Octokit::TooManyRequests, Octokit::TooManyLoginAttempts
          github_error("rate", :too_many_requests)
        rescue Octokit::Unauthorized, Octokit::Forbidden
          github_error("access", :forbidden)
        rescue Octokit::Error, Faraday::Error, Timeout::Error
          github_error("api", :bad_gateway)
        end
      end
    end

    def github_error(code, status)
      render json: { code: code, errors: [I18n.t("vsl.github_errors.#{code}")] }, status: status
    end
  end
end
