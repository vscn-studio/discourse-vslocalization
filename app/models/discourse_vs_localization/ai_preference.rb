# frozen_string_literal: true

module ::DiscourseVsLocalization
  class AiPreference < ActiveRecord::Base
    self.table_name = "vsl_ai_preferences"
    belongs_to :user
    validates :mode, inclusion: { in: %w[community personal] }
    validates :protocol, inclusion: { in: %w[openai anthropic] }
    validates :model_id, length: { maximum: 200 }
    validates :prompt, :glossary, length: { maximum: Entry::MAX_TEXT }
    validates :prompt, :glossary, :model_id, format: { without: /\x00/ }, allow_nil: true
    validate :personal_connection, if: :personal?

    def self.for_user(user)
      find_or_initialize_by(user_id: user.id)
    end

    def personal?
      mode == "personal"
    end

    def apply(settings)
      self.mode = settings[:mode]
      return self unless personal?
      assign_attributes(settings.slice(:protocol, :model_id, :endpoint, :prompt, :glossary))
      self.endpoint = endpoint.to_s.strip.delete_suffix("/")
      self.model_id = model_id.to_s.strip
      # Never forward a previously saved credential to a changed destination.
      self.encrypted_key = nil if will_save_change_to_endpoint? || will_save_change_to_protocol?
      key = settings[:api_key]
      if key.present?
        if !key.is_a?(String) || key.bytesize > 8192 || key.match?(/[[:cntrl:]]/)
          raise Discourse::InvalidParameters, I18n.t("vsl.ai_key_invalid")
        end
        self.encrypted_key = encryptor.encrypt_and_sign(key, purpose: key_purpose)
      end
      self
    end

    def api_key
      encryptor.decrypt_and_verify(encrypted_key, purpose: key_purpose)
    end

    def payload
      slice(:mode, :protocol, :endpoint, :model_id, :prompt, :glossary).merge(
        has_api_key: encrypted_key.present?
      )
    end

    private

    def key_purpose
      "vsl-ai-user-#{user_id}"
    end

    def encryptor
      key = Rails.application.key_generator.generate_key("discourse-vslocalization/ai-key/v1", 32)
      ActiveSupport::MessageEncryptor.new(key, cipher: "aes-256-gcm", serializer: JSON)
    end

    def personal_connection
      errors.add(:base, I18n.t("vsl.ai_key_required")) if encrypted_key.blank?
      errors.add(:base, I18n.t("vsl.ai_model_required")) if model_id.blank?
      uri = URI.parse(endpoint.to_s)
      unless uri.is_a?(URI::HTTPS) && uri.host.present? && uri.userinfo.nil? && uri.query.nil? &&
               uri.fragment.nil? && (1..65_535).cover?(uri.port) && endpoint.bytesize <= 2048
        errors.add(:base, I18n.t("vsl.ai_endpoint_invalid"))
      end
    rescue URI::InvalidURIError
      errors.add(:base, I18n.t("vsl.ai_endpoint_invalid"))
    end
  end
end
