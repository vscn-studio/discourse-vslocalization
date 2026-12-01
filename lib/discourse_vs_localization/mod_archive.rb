# frozen_string_literal: true

require "compression/safe_zip_reader"

module ::DiscourseVsLocalization
  class ModArchive
    class Invalid < StandardError
    end

    MAX_ZIP = 128.megabytes
    MAX_JSON = 8.megabytes
    MAX_KEYS = 50_000

    def initialize(project)
      @mod_id = project.mod_id
      @languages = { project.source_language => :source, project.target_language => :target }
      @rows = {}
    end

    def read(upload)
      unless upload.is_a?(ActionDispatch::Http::UploadedFile)
        raise Invalid, I18n.t("vsl.import_file_required")
      end
      name = File.basename(upload.original_filename.to_s.tr("\\", "/"))
      case File.extname(name).downcase
      when ".zip"
        check_size!(upload.size, MAX_ZIP)
        read_zip(upload.path)
      when ".json"
        check_size!(upload.size, MAX_JSON)
        field = language(name)
        add_json(File.binread(upload.path), name, @mod_id, field) if field
      else
        raise Invalid, I18n.t("vsl.import_file_required")
      end
      if @rows.empty?
        raise Invalid, I18n.t("vsl.import_no_keys", languages: @languages.keys.join(", "))
      end
      @rows.values
    end

    private

    def check_size!(bytes, max)
      raise Invalid, I18n.t("vsl.import_limit") if bytes > max
    end

    def language(name)
      @languages[name.downcase.delete_suffix(".json").delete_prefix("worldconfig-").tr("_", "-")]
    end

    def read_zip(path)
      Compression::SafeZipReader.open(
        path,
        max_entries: 100_000,
        max_total_bytes: 24.megabytes
      ) do |zip|
        zip
          .entries
          .sort_by(&:name)
          .each do |entry|
            next unless entry.file?
            parts = entry.name.tr("\\", "/").split("/").reject { |part| part == "." }
            if parts.empty? || parts.include?("..") || parts.include?("__MACOSX") ||
                 parts.last.start_with?("._")
              next
            end
            names = parts.map(&:downcase)
            next unless names.last.end_with?(".json")
            lang = names.rindex("lang")
            next unless lang || names.one?
            domain = lang && lang >= 2 && names[lang - 2] == "assets" ? names[lang - 1] : @mod_id
            # Some language packs split a locale into lang/<locale>/*.json.
            field =
              language(names.last) ||
                (lang && lang + 2 < names.size && @languages[names[lang + 1].tr("_", "-")])
            next unless field
            add_json(zip.read_entry(entry, max_bytes: MAX_JSON), entry.name, domain, field)
          end
      end
    rescue Compression::SafeZipReader::Error
      raise Invalid, I18n.t("vsl.import_limit")
    rescue Zip::Error, Zlib::Error, EOFError, ArgumentError, EncodingError
      raise Invalid, I18n.t("vsl.import_bad_zip")
    end

    def add_json(bytes, name, domain, field)
      data = bytes.force_encoding(Encoding::UTF_8)
      raise JSON::ParserError unless data.valid_encoding?
      strings =
        JSON.parse(data.delete_prefix("\uFEFF"), allow_trailing_comma: true, allow_comments: true)
      raise JSON::ParserError unless strings.is_a?(Hash)
      strings.each do |key, value|
        raise JSON::ParserError unless key.valid_encoding? && !key.include?("\0")
        raise JSON::ParserError if value.is_a?(String) && !value.valid_encoding?
        next unless key.present? && value.is_a?(String) && value.present?
        prefixed = key.include?(":")
        key = "#{domain}:#{key}" unless prefixed
        row = @rows[key] ||= { key: key, source: "", target: "", explicit_key_prefix: false }
        row[:explicit_key_prefix] ||= prefixed
        row[field] = value
        raise Invalid, I18n.t("vsl.import_limit") if @rows.size > MAX_KEYS
      end
    rescue JSON::ParserError, EncodingError
      raise Invalid, I18n.t("vsl.import_bad_json", file: name)
    end
  end
end
