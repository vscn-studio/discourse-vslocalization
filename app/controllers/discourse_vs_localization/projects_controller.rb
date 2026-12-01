# frozen_string_literal: true

module ::DiscourseVsLocalization
  class ProjectsController < BaseController
    skip_before_action :check_xhr, only: :page
    before_action :ensure_editor, only: %i[create versions confirm_version import destroy start_ai_batch recover_ai_batch stop_ai_batch]
    rescue_from ModArchive::Invalid do |error|
      render json: { errors: [error.message] }, status: :unprocessable_entity
    end
    rescue_from ActiveRecord::RecordInvalid do |error|
      render json: { errors: error.record.errors.full_messages }, status: :unprocessable_entity
    end

    def page
      project if params[:project_id]
      render "default/empty"
    end

    def index
      projects = Project.all
      if params[:q].present?
        projects =
          projects.where("mod_id ILIKE :q OR metadata->>'name' ILIKE :q", q: pattern(params[:q]))
      end
      data = params[:tab] == "contributors" ? contributors(projects) : list(projects)
      render json: data.merge(can_create: Project.editable_by?(current_user))
    end

    def create
      RateLimiter.new(current_user, "vsl-create", 10, 1.minute).performed!
      mod_id = params.require(:mod_id)
      raise Discourse::InvalidParameters, "mod_id" unless mod_id.is_a?(String)
      version = version_param
      record =
        Project.transaction do
          created =
            Project.create!(
              mod_id: mod_id,
              version: version,
              creator: current_user,
              source_language: SiteSetting.vslocalization_source_language.downcase.tr("_", "-"),
              target_language: SiteSetting.vslocalization_target_language.downcase.tr("_", "-")
            )
          Importer.run(created, current_user, params[:file]) if params[:file].present?
          created
        end
      render json: { project: record.summary }, status: :created
    rescue ActiveRecord::RecordNotUnique
      existing = Project.find_by!(mod_id: mod_id.strip.downcase, version: version)
      render json: {
               errors: [I18n.t("vsl.duplicate_mod")],
               project_id: existing.id
             },
             status: :conflict
    end

    def versions
      mod_id = params.require(:mod_id).to_s.strip.downcase
      raise Discourse::InvalidParameters, "mod_id" unless /\A[a-z][a-z0-9]{0,63}\z/.match?(mod_id)
      RateLimiter.new(current_user, "vsl-version-lookup", 60, 1.minute).performed!
      hijack { render json: { versions: ModMetadata.versions_for(mod_id) } }
    end

    def confirm_version
      raise Discourse::InvalidAccess unless project.keys_manageable_by?(current_user)
      project.with_lock { project.update!(version: version_param) }
      render json: { project: project.summary }
    rescue ActiveRecord::RecordNotUnique
      render json: { errors: [I18n.t("vsl.duplicate_mod")] }, status: :conflict
    end

    def workspace
      reviewed_at = Time.current
      preference = AiPreference.for_user(current_user) if current_user
      single_error = AiSuggestion.unavailable_reason(current_user, preference: preference)
      bulk_error = AiSuggestion.unavailable_reason(current_user, usage: :batch, preference: preference)
      entries = project.entries.included.order(:key)
      if params[:q].present?
        entries =
          entries.where(
            "key ILIKE :q OR source ILIKE :q OR target ILIKE :q",
            q: pattern(params[:q])
          )
      end
      entries =
        case params[:state]
        when "untranslated"
          entries.where("target !~ '[^[:space:]]'")
        when "review"
          entries.where(confirmed: false).where("target ~ '[^[:space:]]'")
        when "confirmed"
          entries.where(confirmed: true)
        else
          entries
        end
      render json:
               paginate(entries, &:payload).merge(
                 project: project.summary,
                 versions: Project.where(mod_id: project.mod_id).order(:version).pluck(:id, :version)
                   .map { |id, version| { id: id, version: version } },
                 can_push: current_user&.admin? && RepositorySync.enabled? && RepositoryBinding.exists?(project_id: project.id),
                 reviewed_at: reviewed_at.iso8601(6),
                 can_manage_keys: project.keys_manageable_by?(current_user),
                 repository_sync: RepositorySync.enabled?,
                 repository_conflicts: RepositorySync.enabled? && RepositoryBinding.conflicted_entries(project).exists?,
                 can_edit: Project.editable_by?(current_user),
                 can_delete: Project.deletable_by?(current_user),
                 ai_enabled: single_error.nil?,
                 ai_disabled_reason: single_error && I18n.t("vsl.ai_errors.#{single_error}"),
                 ai_batch_enabled: bulk_error.nil?,
                 ai_batch_disabled_reason: bulk_error && I18n.t("vsl.ai_errors.#{bulk_error}"),
                 ai_batch: AiBatch.find_by(project_id: project.id)&.payload(current_user)
               )
    end

    def ai_batch
      render json: { batch: AiBatch.find_by(project_id: project.id)&.payload(current_user) }
    end

    def start_ai_batch
      reason = AiSuggestion.unavailable_reason(current_user, usage: :batch)
      raise AiSuggestion::Unavailable, reason if reason
      RateLimiter.new(current_user, "vsl-start-ai-batch", 10, 1.minute).performed!
      render json: { batch: AiBatch.start!(project, current_user).payload(current_user) }, status: :accepted
    end

    def recover_ai_batch
      batch = AiBatch.find_by!(project_id: project.id, id: params.require(:batch_id))
      raise Discourse::InvalidAccess unless batch.user_id == current_user.id
      batch.recover!
      render json: { batch: batch.reload.payload(current_user) }, status: :accepted
    end

    def stop_ai_batch
      batch = AiBatch.find_by!(project_id: project.id, id: params.require(:batch_id))
      batch.stop!(current_user)
      render json: { batch: batch.payload(current_user) }
    end

    def import
      RateLimiter.new(current_user, "vsl-file-import", 10, 1.minute).performed!
      result = Importer.run(project, current_user, params[:file])
      render json: { project: project.summary, result: result }
    end

    def destroy
      raise Discourse::InvalidAccess unless Project.deletable_by?(current_user)
      project.with_lock { project.destroy! }
      head :no_content
    end

    private

    def version_param
      value = params[:version]
      raise Discourse::InvalidParameters, I18n.t("vsl.invalid_version") unless value.is_a?(String) && value.strip.present?
      value.strip
    end

    def activity(projects)
      revisions =
        Revision
          .joins(:entry, :user)
          .where(vsl_entries: { project_id: projects.select(:id) })
          .where("users.id > 0")
      if params[:contributor].present?
        revisions =
          revisions.where("users.username_lower LIKE ?", pattern(params[:contributor].downcase))
      end
      revisions
    end

    def contributors(projects)
      revisions = activity(projects)
      vote_totals = ContributorVote.group(:contributor_id).select("contributor_id, SUM(value) AS score")
      order =
        case params[:sort]
        when "name"
          "users.username_lower ASC"
        when "updated"
          "MAX(vsl_revisions.created_at) DESC"
        when "contributions"
          "COUNT(*) DESC"
        else
          "score DESC, COUNT(*) DESC"
        end
      rows =
        revisions
          .joins("LEFT JOIN (#{vote_totals.to_sql}) vote_totals ON vote_totals.contributor_id = users.id")
          .group("users.id", "vote_totals.score")
          .select(
            "users.id AS contributor_id, users.username, users.uploaded_avatar_id, COALESCE(vote_totals.score, 0) AS score, COUNT(*) AS edits, COUNT(DISTINCT vsl_entries.project_id) AS mods, MAX(vsl_revisions.created_at) AS last_edit"
          )
          .order(Arel.sql(order), "users.id")
      paginate(rows, total: revisions.distinct.count(:user_id)) do |row|
        {
          id: row.contributor_id,
          score: row.score,
          username: row.username,
          avatar_template: User.avatar_template(row.username, row.uploaded_avatar_id),
          edits: row.edits,
          mods: row.mods,
          last_edit: row.last_edit
        }
      end
    end

    def list(projects)
      complete = "total_count > 0 AND confirmed_count = total_count"
      projects =
        params[:tab] == "completed" ? projects.where(complete) : projects.where.not(complete)
      projects = projects.where(id: activity(projects).select("vsl_entries.project_id")) if params[
        :contributor
      ].present?
      progress =
        {
          "zero" => "confirmed_count = 0",
          "low" => "confirmed_count > 0 AND confirmed_count * 2 < total_count",
          "high" => "confirmed_count * 2 >= total_count AND confirmed_count < total_count",
          "full" => complete
        }[
          params[:progress]
        ]
      projects = projects.where(progress) if progress
      # Each catalog row links to the most recently active version matching these filters.
      representatives = projects.select("DISTINCT ON (mod_id) id").order(:mod_id, updated_at: :desc, id: :desc)
      projects = Project.where(id: representatives)
      projects =
        case params[:sort]
        when "name"
          projects.order(Arel.sql("LOWER(COALESCE(metadata->>'name', mod_id))"))
        when "progress"
          projects.order(
            Arel.sql("COALESCE(confirmed_count::float / NULLIF(total_count, 0), 0) DESC")
          )
        else
          projects.order(updated_at: :desc)
        end
      paginate(projects.preload(:creator).order(:id), &:summary)
    end
  end
end
