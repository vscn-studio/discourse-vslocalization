# frozen_string_literal: true

module ::DiscourseVsLocalization
  class ContributorsController < BaseController
    before_action :ensure_editor, only: :vote

    def show
      revisions = Revision.where(user_id: contributor.id).joins(:entry)
      totals = revisions.group(:action).count
      projects =
        revisions
          .joins(entry: :project)
          .group("vsl_projects.id")
          .select(<<~SQL)
          vsl_projects.id AS project_id, vsl_projects.mod_id, vsl_projects.version,
          COALESCE(NULLIF(vsl_projects.metadata->>'name', ''), vsl_projects.mod_id) AS mod_name,
          COUNT(*) AS edits, COUNT(DISTINCT vsl_revisions.entry_id) AS keys,
          MAX(vsl_revisions.created_at) AS last_edit
        SQL
          .order(Arel.sql("MAX(vsl_revisions.created_at) DESC, vsl_projects.id"))
      mods = revisions.distinct.count("vsl_entries.project_id")
      render json: {
               person: {
                 id: contributor.id,
                 username: contributor.username,
                 avatar_template: contributor.avatar_template,
                 name: (contributor.name if SiteSetting.enable_names?)
               },
               edits: totals.values.sum,
               actions: totals,
               translation: translation_metrics(revisions, totals),
               keys: revisions.distinct.count(:entry_id),
               last_edit: revisions.maximum(:created_at),
               projects:
                 paginate(projects, total: mods) { |row|
                   row.slice(:project_id, :mod_id, :mod_name, :version, :edits, :keys, :last_edit)
                 },
               votes: ContributorVote.summary(contributor, current_user)
             }
    end

    def voters
      votes =
        ContributorVote
          .where(contributor_id: contributor.id)
          .preload(:voter)
          .order(updated_at: :desc, id: :desc)
      render json:
               paginate(votes) { |vote|
                 {
                   username: vote.voter.username,
                   avatar_template: vote.voter.avatar_template,
                   value: vote.value
                 }
               }
    end

    def vote
      raise Discourse::InvalidAccess unless ContributorVote.allowed?(contributor, current_user)
      value = { "up" => 1, "down" => -1, "none" => 0 }[params[:direction]]
      raise Discourse::InvalidParameters, "direction" if value.nil?
      RateLimiter.new(current_user, "vsl-contributor-vote", 30, 1.minute).performed!
      pair = { contributor_id: contributor.id, voter_id: current_user.id }
      if value.zero?
        ContributorVote.where(pair).delete_all
      else
        ContributorVote.upsert(pair.merge(value: value), unique_by: %i[contributor_id voter_id])
      end
      render json: { votes: ContributorVote.summary(contributor, current_user) }
    end

    private

    def translation_metrics(revisions, totals)
      # Source-only edits, confirmations without a new target, imports and restores do not author a translation.
      changed_target =
        "COALESCE(vsl_revisions.before->>'target', '') IS DISTINCT FROM (vsl_revisions.after->>'target')"
      writes =
        revisions
          .where(action: %w[create edit confirm ai])
          .where(changed_target)
          .where("vsl_revisions.after->>'target' ~ '[^[:space:]]'")
      origins =
        writes.group(
          Arel.sql(
            "CASE WHEN vsl_revisions.action = 'ai' THEN 'batch' ELSE vsl_revisions.translation_origin END"
          )
        ).count
      known = origins.values.sum - origins.fetch(nil, 0)
      assisted =
        origins.fetch("batch", 0) + origins.fetch("suggestion", 0) +
          origins.fetch("revised_suggestion", 0)
      requests = AiSuggestionUse.where(user_id: contributor.id).group(:proofreading).count
      {
        known: known,
        assisted: assisted,
        unknown: origins.fetch(nil, 0),
        batch: origins.fetch("batch", 0),
        direct: origins.fetch("suggestion", 0),
        revised: origins.fetch("revised_suggestion", 0),
        unlinked: origins.fetch("unlinked", 0),
        unlinked_proofreads:
          writes
            .where(translation_origin: "unlinked")
            .where("vsl_revisions.before->>'target' ~ '[^[:space:]]'")
            .count,
        suggestions: requests.values.sum,
        ai_proofreads: requests.fetch(true, 0),
        confirmations: totals.fetch("confirm", 0),
        confirmations_with_edits: revisions.where(action: "confirm").where(changed_target).count
      }
    end

    def contributor
      @contributor ||=
        User
          .where("users.id > 0")
          .where(id: Revision.select(:user_id))
          .find(params[:contributor_id])
    end
  end
end
