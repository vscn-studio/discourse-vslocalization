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
      system = editorial_instructions(project, preference) + "\nReturn only the translated value."
      content = { mod: project.mod_id, key: entry.key, source: source, current_translation: target }
      complete(user, preference, system, content.to_json, usage)
    end

    def self.generate_batch(project, entries, user)
      return {} if entries.empty?
      if entries.one?
        entry = entries.first
        return { entry.id => generate(project, entry, entry.source, entry.target, user, usage: :batch) }
      end

      preference = AiPreference.for_user(user)
      system = editorial_instructions(project, preference) + <<~PROMPT

        For this batch, apply the editorial and glossary rules to each entry separately.
        Single-entry instructions about plain text apply to the translation field only.
        Return a JSON array with one object per input id: {"id": <input id>, "translation": "<translated value>"}.
        Copy each id exactly once. Preserve whitespace and line breaks inside the JSON strings.
      PROMPT
      content = { mod: project.mod_id, entries: entries.map { |entry| entry.slice(:id, :key, :source) } }
      reply = complete(user, preference, system, content.to_json, :batch)
      batch_translations(reply, entries)
    end

    def self.test!(user, preference)
      complete(user, preference, "Reply with OK.", "Connection test", :test)
    end

    def self.editorial_instructions(project, preference)
      system = <<~PROMPT
        Translate or proofread the supplied Vintage Story language entries from #{project.source_language} to #{project.target_language}.
        Preserve placeholders, formatting tags, whitespace and line breaks.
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
      system
    end

    def self.batch_translations(reply, entries)
      json = reply.strip
      if json.start_with?("```") && json.end_with?("```")
        json = json.sub(/\A```(?:json)?\s*/i, "").delete_suffix("```")
      end
      rows = JSON.parse(json)
      return {} unless rows.is_a?(Array)

      expected = entries.index_by { |entry| entry.id.to_s }
      seen = Set.new
      translations = {}
      rows.each do |row|
        next unless row.is_a?(Hash)
        id = expected[row["id"].to_s]&.id
        next unless id
        if !seen.add?(id)
          translations.delete(id)
        elsif valid_text?(row["translation"])
          translations[id] = row["translation"]
        end
      end
      translations
    rescue JSON::ParserError
      {}
    end

    def self.valid_text?(value)
      value.is_a?(String) && value.valid_encoding? && value.present? &&
        value.length <= Entry::MAX_TEXT && !value.include?("\0")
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
      raise Unavailable, "response" unless valid_text?(result)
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
    private_class_method :editorial_instructions, :batch_translations, :valid_text?, :complete
  end
end
