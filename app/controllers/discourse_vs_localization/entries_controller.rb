# frozen_string_literal: true

module ::DiscourseVsLocalization
  class EntriesController < BaseController
    before_action :ensure_editor, except: :history
    rescue_from Editor::Conflict do |error|
      render json: { errors: [error.message], entry: error.entry.payload }, status: :conflict
    end
    rescue_from ActiveRecord::RecordInvalid do |error|
      render json: { errors: error.record.errors.full_messages }, status: :unprocessable_entity
    end

    def create
      entry =
        editor.create!(
          key: text_param(:key, 512),
          source: text_param(:source),
          target: text_param(:target)
        )
      render json: { entry: entry.payload, project: project.summary }, status: :created
    end

    def update
      entry =
        editor.change!(
          params[:entry_id],
          version: params.require(:version),
          source: text_param(:source),
          target: text_param(:target),
          confirm: params[:confirm].to_s == "true",
          suggestion_id: params[:suggestion_id]
        )
      render json: { entry: entry.payload, project: project.summary }
    end

    def history
      entry = project.entries.find(params[:entry_id])
      raise Discourse::InvalidAccess unless entry.included? || project.keys_manageable_by?(current_user)
      render json:
               paginate(entry.revisions.preload(:user).order(version: :desc), &:payload).merge(
                 entry: entry.payload
               )
    end

    def added
      raise Discourse::InvalidAccess unless project.keys_manageable_by?(current_user)
      entries = project.entries.joins(:creation_revision).preload(creation_revision: :user)
      if params[:username].present?
        users = User.where("username_lower LIKE ?", pattern(params[:username].to_s.downcase))
        entries = entries.where(vsl_revisions: { user_id: users.select(:id) })
      end
      render json: paginate(entries.order(:key)) { |entry|
        entry.payload.merge(added_by: entry.creation_revision.user&.username)
      }
    end

    def inclusion
      value = params[:included].to_s
      raise Discourse::InvalidParameters, "included" unless %w[true false].include?(value)
      entry = editor.set_included!(params[:entry_id], version: params.require(:version), included: value == "true")
      render json: { entry: entry.payload }
    end

    def bulk
      mode = params.require(:mode)
      raise Discourse::InvalidParameters, "mode" unless %w[save confirm].include?(mode)
      rows = params.fetch(:drafts, [])
      raise Discourse::InvalidParameters, "drafts" unless rows.is_a?(Array)
      drafts = rows.map do |row|
        raise Discourse::InvalidParameters, "drafts" unless row.is_a?(ActionController::Parameters)
        id = Integer(row.require(:id).to_s, 10, exception: false)
        raise Discourse::InvalidParameters, "id" unless id&.positive?
        {
          id: id, version: row.require(:version), source: text_param(:source, from: row),
          target: text_param(:target, from: row), suggestion_id: row[:suggestion_id]
        }
      end
      raise Discourse::InvalidParameters, "id" unless drafts.pluck(:id).uniq.size == drafts.size
      cutoff = reviewed_at if mode == "confirm"
      render json: editor.bulk!(drafts, confirm: mode == "confirm", reviewed_at: cutoff)
    end

    def restore
      entry =
        editor.change!(
          params[:entry_id],
          version: params.require(:version),
          restore: params.require(:restore)
        )
      render json: { entry: entry.payload, project: project.summary }
    end

    def suggest
      user = current_user
      record = project
      entry = project.entries.included.find(params[:entry_id])
      source = text_param(:source)
      target = text_param(:target)
      RateLimiter.new(user, "vsl-ai-suggestion", 10, 1.minute).performed!
      render_ai_result do
        suggestion = AiSuggestion.generate(record, entry, source, target, user)
        usage = AiSuggestionUse.record!(entry, user, target, suggestion)
        { suggestion: suggestion, suggestion_id: usage.id }
      end
    end

    private

    def reviewed_at
      [Time.iso8601(params.require(:reviewed_at)), Time.current].min
    rescue ArgumentError, TypeError
      raise Discourse::InvalidParameters, "reviewed_at"
    end

    def editor
      Editor.new(project, current_user)
    end

    def text_param(name, limit = Entry::MAX_TEXT, from: params)
      value = from.fetch(name)
      unless value.is_a?(String) && value.length <= limit && !value.include?("\0")
        raise Discourse::InvalidParameters, name.to_s
      end
      value
    end
  end
end
