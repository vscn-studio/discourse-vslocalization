# frozen_string_literal: true

require "json"

module ::DiscourseVsLocalization
  module LanguageFile
    def self.parse(bytes)
      text = bytes.dup.force_encoding(Encoding::UTF_8)
      # Some shipped tooltips contain literal line breaks and tabs inside quoted strings.
      raise JSON::ParserError unless text.valid_encoding? && !text.match?(/[\x00-\x08\x0B\x0C\x0E-\x1F]/)
      # Discourse's Oj-backed JSON.parse ignores the json gem's trailing-comma option.
      values = JSON::Parser.parse(
        text.delete_prefix("\uFEFF"),
        allow_comments: true,
        allow_trailing_comma: true,
        allow_duplicate_key: true, # Vintage Story uses the last value.
        allow_control_characters: true
      )
      raise JSON::ParserError unless values.is_a?(Hash)
      values
    end

    def self.key(domain, stored)
      stored.include?(":") ? stored : "#{domain}:#{stored}"
    end

    def self.stored_key(domain, key, prefixed)
      namespace, separator, local = key.partition(":")
      return local if !prefixed && namespace == domain && separator.present? && !local.include?(":")
      key
    end

    def self.dump(values, original)
      indent = original&.match(/^[ \t]+(?=")/)&.to_s || "  "
      content = JSON.pretty_generate(values, indent: indent) + "\n"
      content = content.gsub("\n", "\r\n") if original&.include?("\r\n")
      original&.start_with?("\uFEFF") ? "\uFEFF#{content}" : content
    end
  end
end
