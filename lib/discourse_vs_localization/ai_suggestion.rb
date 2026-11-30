# frozen_string_literal: true

require "timeout"

module ::DiscourseVsLocalization
  class AiSuggestion
    REQUEST_TIMEOUT = 60

    class Unavailable < StandardError
      attr_reader :code

      def initialize(code = "response")
        @code = code
        super(I18n.t("vsl.ai_errors.#{code}"))
      end
    end

    def self.community_enabled?
      !!(
        defined?(::DiscourseAi::Completions::Llm) && SiteSetting.discourse_ai_enabled &&
          SiteSetting.ai_default_llm_model.present?
      )
    end

    def self.unavailable_reason(user, usage: :suggestion, preference: nil)
      return "unavailable" unless SiteSetting.vslocalization_ai_enabled && user
      preference ||= AiPreference.for_user(user)
      return preference.encrypted_key.present? ? nil : "credentials" if preference.personal?
      single = SiteSetting.vslocalization_community_ai_suggestions_enabled
      bulk = SiteSetting.vslocalization_community_ai_bulk_enabled
      case usage
      when :suggestion
        return "community_suggestions_disabled" unless single
      when :batch
        return "community_bulk_disabled" unless bulk
      when :test
        return "community_disabled" unless single || bulk
      end
      "unavailable" unless community_enabled?
    end

    def self.generate(project, entry, source, target, user, usage: :suggestion)
      preference = AiPreference.for_user(user)
      system = <<~PROMPT
        Translate or proofread the supplied Vintage Story language entry from #{project.source_language} to #{project.target_language}.
        Return only the translated value. Preserve placeholders, formatting tags, whitespace and line breaks.
        Follow this editorial guidance:
        #{SiteSetting.vslocalization_ai_prompt}
        Apply this terminology glossary:
        #{SiteSetting.vslocalization_ai_glossary}
      PROMPT
      if preference.personal?
        if preference.prompt.present?
          system << "\nAdditional editorial guidance:\n#{preference.prompt}\n"
        end
        if preference.glossary.present?
          system << "\nAdditional terminology:\n#{preference.glossary}\n"
        end
      end
      content = { mod: project.mod_id, key: entry.key, source: source, current_translation: target }
      complete(user, preference, system, content.to_json, usage)
    end

    def self.test!(user, preference)
      complete(user, preference, "Reply with OK.", "Connection test", :test)
    end

    def self.complete(user, preference, system, content, usage)
      reason = unavailable_reason(user, usage: usage, preference: preference)
      raise Unavailable, reason if reason
      result =
        Timeout.timeout(REQUEST_TIMEOUT) do
          if preference.personal?
            PersonalAi.complete(preference, system, content)
          else
            prompt =
              ::DiscourseAi::Completions::Prompt.new(
                system,
                messages: [{ type: :user, content: content }]
              )
            ::DiscourseAi::Completions::Llm.proxy(SiteSetting.ai_default_llm_model).generate(
              prompt,
              user: user,
              feature_name: "vs_localization"
            )
          end
        end
      unless result.is_a?(String) && result.valid_encoding? && result.present? &&
               result.length <= Entry::MAX_TEXT && !result.include?("\0")
        raise Unavailable, "response"
      end
      result
    rescue Unavailable
      raise
    rescue Timeout::Error, Errno::ETIMEDOUT
      raise Unavailable, "timeout"
    rescue SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError
      raise Unavailable, "connection"
    rescue StandardError => error
      Rails.logger.warn("VS localization AI request failed (#{error.class})")
      raise Unavailable, "provider"
    end
    private_class_method :complete
  end
end
