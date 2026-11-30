# frozen_string_literal: true

module ::DiscourseVsLocalization
  class AiPreferencesController < BaseController
    before_action :ensure_editor
    before_action { response.headers["Cache-Control"] = "no-store" }

    rescue_from ActiveRecord::RecordInvalid do |error|
      render json: { errors: error.record.errors.full_messages }, status: :unprocessable_entity
    end

    def show
      render json: {
               preference: AiPreference.for_user(current_user).payload,
               community_available: AiSuggestion.community_enabled?,
               community_suggestions: SiteSetting.vslocalization_community_ai_suggestions_enabled,
               community_bulk: SiteSetting.vslocalization_community_ai_bulk_enabled,
               site_enabled: SiteSetting.vslocalization_ai_enabled
             }
    end

    def update
      current_user.with_lock { AiPreference.for_user(current_user).apply(settings).save! }
      head :no_content
    end

    def test
      user = current_user
      RateLimiter.new(user, "vsl-test-ai", 6, 1.minute).performed!
      preference = AiPreference.for_user(user).apply(settings)
      preference.validate!
      render_ai_result do
        AiSuggestion.test!(user, preference)
        { success: true }
      end
    end

    private

    def settings
      settings = params.require(:preference)
      unless settings.is_a?(ActionController::Parameters)
        raise Discourse::InvalidParameters, "preference"
      end
      settings.permit(:mode, :protocol, :endpoint, :model_id, :api_key, :prompt, :glossary)
    end
  end
end
