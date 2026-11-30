# frozen_string_literal: true

require "net/http"

module ::DiscourseVsLocalization
  class PersonalAi
    def self.complete(preference, system, content)
      anthropic = preference.protocol == "anthropic"
      uri = URI.parse(preference.endpoint)
      suffix = anthropic ? "/messages" : "/chat/completions"
      uri.path = uri.path.delete_suffix("/") + suffix unless uri.path.end_with?(suffix)
      messages = [{ role: "user", content: content }]
      body = { model: preference.model_id, messages: messages }
      request = Net::HTTP::Post.new(uri.request_uri, "Content-Type" => "application/json")
      key = preference.api_key
      raise AiSuggestion::Unavailable, "credentials" if key.blank?
      if anthropic
        request["x-api-key"] = key
        request["anthropic-version"] = "2023-06-01"
        body.merge!(system: system, max_tokens: 4096)
      else
        request["Authorization"] = "Bearer #{key}"
        messages.unshift(role: "system", content: system)
      end
      request.body = body.to_json
      data = perform(uri, request)
      raise AiSuggestion::Unavailable, "response" unless data.is_a?(Hash)
      if anthropic
        parts = data["content"]
        raise AiSuggestion::Unavailable, "response" unless parts.is_a?(Array)
        parts
          .filter_map do |part|
            part["text"] if part.is_a?(Hash) && part["type"] == "text" && part["text"].is_a?(String)
          end
          .join
      else
        choices = data["choices"]
        message = choices.first["message"] if choices.is_a?(Array) && choices.first.is_a?(Hash)
        message["content"] if message.is_a?(Hash)
      end
    rescue ActiveSupport::MessageEncryptor::InvalidMessage
      raise AiSuggestion::Unavailable, "credentials"
    rescue JSON::ParserError
      raise AiSuggestion::Unavailable, "response"
    end

    def self.perform(uri, request)
      # Player endpoints must resolve to a public address, even for hosts trusted by the site.
      detector = FinalDestination::SSRFDetector
      address = detector.lookup_and_filter_ips(uri.hostname).find { |ip| detector.ip_allowed?(ip) }
      raise AiSuggestion::Unavailable, "endpoint" unless address
      http = FinalDestination::HTTP.new(uri.hostname, uri.port, nil)
      http.ipaddr = address
      http.use_ssl = true
      http.verify_mode = OpenSSL::SSL::VERIFY_PEER
      http.open_timeout = http.write_timeout = 10
      http.read_timeout = AiSuggestion::REQUEST_TIMEOUT
      raw = +""
      http.start do
        http.request(request) do |response|
          case response.code.to_i
          when 200..299
            response.read_body do |chunk|
              if raw.bytesize + chunk.bytesize > 1.megabyte
                raise AiSuggestion::Unavailable, "response"
              end
              raw << chunk
            end
          when 301..399
            raise AiSuggestion::Unavailable, "endpoint"
          when 401, 403
            raise AiSuggestion::Unavailable, "credentials"
          when 408, 504
            raise AiSuggestion::Unavailable, "timeout"
          when 429
            raise AiSuggestion::Unavailable, "rate_limit"
          else
            raise AiSuggestion::Unavailable, "provider"
          end
        end
      end
      JSON.parse(raw)
    rescue FinalDestination::SSRFDetector::DisallowedIpError
      raise AiSuggestion::Unavailable, "endpoint"
    end
    private_class_method :perform
  end
end
