# frozen_string_literal: true

require "compression/safe_zip_reader"

module ::DiscourseVsLocalization
  class ModArchive
    class Unavailable < StandardError
    end
    class NotFound < StandardError
    end

    HOSTS = %w[mods.vintagestory.at moddbcdn.vintagestory.at].freeze

    def self.download(url, limit)
      file =
        FileHelper.download(
          url,
          max_file_size: limit,
          tmp_file_name: "vsl",
          read_timeout: 30,
          follow_redirect: true
        )
      raise Unavailable unless file
      yield file
    ensure
      file&.close!
    end

    def self.official_url(value)
      uri = URI.parse(value.to_s)
      if uri.is_a?(URI::HTTPS) && HOSTS.include?(uri.host) && uri.port == 443 && !uri.userinfo
        uri.to_s
      end
    rescue URI::InvalidURIError
      nil
    end

    def self.lookup(mod_id)
      data =
        download("https://mods.vintagestory.at/api/mod/#{mod_id}", 8.megabytes) do |file|
          JSON.parse(file.read)
        end
      raise Unavailable unless data.is_a?(Hash)
      raise NotFound if data["statuscode"].to_i == 404
      mod = data["mod"]
      raise Unavailable unless data["statuscode"].to_i == 200 && mod.is_a?(Hash)
      release =
        Array(mod["releases"])
          .select { |r| r.is_a?(Hash) && r["modidstr"].to_s.downcase == mod_id }
          .max_by { |r| [r["created"].to_s, r["releaseid"].to_i] }
      metadata = {
        "name" => mod["name"],
        "author" => mod["author"],
        "logo" => official_url(mod["logofile"]),
        "description" => Nokogiri::HTML5.fragment(mod["text"].to_s).text.squish.truncate(420),
        "official_url" => "https://mods.vintagestory.at/show/mod/#{mod["assetid"].to_i}",
        "release" => release&.dig("modversion"),
        "game_versions" => Array(release&.dig("tags"))
      }.compact
      [metadata, official_url(release&.dig("mainfile"))]
    rescue OpenURI::HTTPError => error
      raise NotFound if error.io.status.first.to_i == 404
      raise
    end

    def self.read(path, source_language, target_language)
      texts = { source_language => {}, target_language => {} }
      Compression::SafeZipReader.open(
        path,
        max_entries: 100_000,
        max_total_bytes: 24.megabytes
      ) do |zip|
        zip
          .entries
          .sort_by(&:name)
          .each do |entry|
            match =
              entry
                .name
                .tr("\\", "/")
                .match(
                  %r{(?:\A|/)assets/([a-z0-9_-]+)/lang/(?:[^/]+/)*(?:worldconfig-)?([a-z0-9_-]+)\.json\z}i
                )
            next unless match
            domain = match[1].downcase
            language = texts[match[2].downcase.tr("_", "-")]
            next unless language
            data =
              zip
                .read_entry(entry, max_bytes: 8.megabytes)
                .force_encoding(Encoding::UTF_8)
                .delete_prefix("\uFEFF")
            strings = JSON.parse(data, allow_trailing_comma: true, allow_comments: true)
            raise Unavailable unless strings.is_a?(Hash)
            strings.each do |key, value|
              next unless value.is_a?(String) && key.present?
              key = "#{domain}:#{key}" unless key.include?(":")
              language[key] = value
            end
          end
      end
      source, target = texts.values
      (source.keys | target.keys).filter_map do |key|
        original, translation = source[key].to_s, target[key].to_s
        next if original.blank? && translation.blank?
        { key: key, source: original, target: translation }
      end
    end
  end
end
