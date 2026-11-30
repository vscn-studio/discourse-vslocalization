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
      render json:
               paginate(entry.revisions.preload(:user).order(version: :desc), &:payload).merge(
                 entry: entry.payload
               )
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
      entry = project.entries.find(params[:entry_id])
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

    def editor
      Editor.new(project, current_user)
    end

    def text_param(name, limit = Entry::MAX_TEXT)
      value = params.fetch(name)
      unless value.is_a?(String) && value.length <= limit && !value.include?("\0")
        raise Discourse::InvalidParameters, name.to_s
      end
      value
    end
  end
end
