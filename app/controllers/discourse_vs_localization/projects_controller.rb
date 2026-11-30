# frozen_string_literal: true

module ::DiscourseVsLocalization
  class ProjectsController < BaseController
    skip_before_action :check_xhr, only: :page
    before_action :ensure_editor, only: %i[create retry_import]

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
      record =
        Project.create!(
          mod_id: mod_id,
          creator: current_user,
          source_language: SiteSetting.vslocalization_source_language.downcase.tr("_", "-"),
          target_language: SiteSetting.vslocalization_target_language.downcase.tr("_", "-")
        )
      render json: { project: record.summary }, status: :created
    rescue ActiveRecord::RecordNotUnique
      existing = Project.find_by!(mod_id: mod_id.strip.downcase)
      render json: {
               errors: [I18n.t("vsl.duplicate_mod")],
               project_id: existing.id
             },
             status: :conflict
    rescue ActiveRecord::RecordInvalid => error
      render json: { errors: error.record.errors.full_messages }, status: :unprocessable_entity
    end

    def workspace
      entries = project.entries.order(:key)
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
                 can_edit: Project.editable_by?(current_user),
                 ai_enabled: AiSuggestion.enabled?
               )
    end

    def retry_import
      RateLimiter.new(current_user, "vsl-retry-import", 5, 1.minute).performed!
      project.with_lock do
        if %w[failed not_found empty].include?(project.import_state)
          project.update!(import_state: "pending")
          ActiveRecord.after_all_transactions_commit do
            Jobs.enqueue(:vsl_import_languages, project_id: project.id)
          end
        end
      end
      render json: { project: project.summary }
    end

    private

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
      order =
        case params[:sort]
        when "name"
          "users.username_lower ASC"
        when "updated"
          "MAX(vsl_revisions.created_at) DESC"
        else
          "COUNT(*) DESC"
        end
      rows =
        revisions
          .group("users.id")
          .select(
            "users.username, COUNT(*) AS edits, COUNT(DISTINCT vsl_entries.project_id) AS mods, MAX(vsl_revisions.created_at) AS last_edit"
          )
          .order(Arel.sql(order), "users.id")
      paginate(rows, total: revisions.distinct.count(:user_id)) do |row|
        { username: row.username, edits: row.edits, mods: row.mods, last_edit: row.last_edit }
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
