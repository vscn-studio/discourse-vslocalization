# frozen_string_literal: true

module ::DiscourseVsLocalization
  class AiSuggestion
    class Unavailable < StandardError
    end

    def self.enabled?
      !!(
        SiteSetting.vslocalization_ai_enabled && defined?(::DiscourseAi::Completions::Llm) &&
          SiteSetting.discourse_ai_enabled && SiteSetting.ai_default_llm_model.present?
      )
    end

    def self.generate(project, entry, source, target, user)
      raise Unavailable unless enabled?
      system = <<~PROMPT
        Translate or proofread the supplied Vintage Story language entry from #{project.source_language} to #{project.target_language}.
        Return only the translated value. Preserve placeholders, formatting tags, whitespace and line breaks.
        Follow this editorial guidance:
        #{SiteSetting.vslocalization_ai_prompt}
        Apply this terminology glossary:
        #{SiteSetting.vslocalization_ai_glossary}
      PROMPT
      prompt =
        ::DiscourseAi::Completions::Prompt.new(
          system,
          messages: [
            {
              type: :user,
              content: {
                mod: project.mod_id,
                key: entry.key,
                source: source,
                current_translation: target
              }.to_json
            }
          ]
        )
      result =
        ::DiscourseAi::Completions::Llm.proxy(SiteSetting.ai_default_llm_model).generate(
          prompt,
          user: user,
          feature_name: "vs_localization"
        )
      unless result.is_a?(String) && result.present? && result.length <= Entry::MAX_TEXT && !result.include?("\0")
        raise Unavailable
      end
      result
    rescue StandardError => error
      Rails.logger.warn("VS localization AI unavailable (#{error.class})")
      raise Unavailable
    end
  end
end
