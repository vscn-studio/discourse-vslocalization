# frozen_string_literal: true

module ::DiscourseVsLocalization
  module LanguageFile
    def self.parse(bytes)
      text = bytes.dup.force_encoding(Encoding::UTF_8)
      raise JSON::ParserError unless text.valid_encoding?
      # Vintage Story's dictionaries can repeat a key. The game uses its last value.
      values = JSON.parse(
        text.delete_prefix("\uFEFF"), allow_comments: true, allow_trailing_comma: true,
        allow_duplicate_key: true
      )
      raise JSON::ParserError unless values.is_a?(Hash)
      values
    end
  end
end
