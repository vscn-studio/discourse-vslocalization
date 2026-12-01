# frozen_string_literal: true

require "open-uri"

module ::DiscourseVsLocalization
  module ModMetadata
    def self.from_library(mod_id)
      return unless SiteSetting.respond_to?(:vsmod_enabled) && SiteSetting.vsmod_enabled
      return unless defined?(::DiscourseVsmod::CatalogEntry)

      catalog = ::DiscourseVsmod::CatalogEntry.available
      matches =
        matching(catalog, "payload", "modidstrs", mod_id).limit(2).pluck(:asset_id, :payload)
      return if matches.length > 1 # The official API can resolve a reused mod ID.
      asset_id, row = matches.first
      snapshots = ::DiscourseVsmod::Project.where(source_available: true)
      if asset_id
        snapshot = snapshots.where(asset_id: asset_id).pick(:snapshot) || {}
      else
        found =
          matching(snapshots, "snapshot", "identifiers", mod_id).limit(2).pluck(
            :asset_id,
            :snapshot
          )
        return unless found.one?
        asset_id, snapshot = found.first
        row = {}
      end
      releases = Array(snapshot["releases"]).select { |r| r["identifier"].to_s.casecmp?(mod_id) }
      release = releases.first
      build(
        asset_id: asset_id,
        name: row["name"].presence || snapshot["name"],
        author: row["author"].presence || snapshot["author"],
        logos: [row["logo"], snapshot["logo"]],
        description: row["summary"].presence || snapshot["description_cooked"],
        versions: releases.pluck("version"),
        game_versions: release&.dig("game_versions")
      )
    end

    def self.from_api(mod, mod_id)
      releases =
        Array(mod["releases"])
          .select { |r| r.is_a?(Hash) && r["modidstr"].to_s.casecmp?(mod_id) }
          .sort_by { |r| [r["created"].to_s, r["releaseid"].to_i] }.reverse
      build(
        asset_id: mod["assetid"],
        name: mod["name"],
        author: mod["author"],
        logos: [mod["logofile"], mod["logofiledb"]],
        description: mod["text"],
        versions: releases.pluck("modversion"),
        game_versions: releases.first&.dig("tags")
      )
    end

    def self.fetch_official(mod_id)
      Rails.cache.fetch("vsl-official-metadata/#{mod_id}", expires_in: 15.minutes) { download_official(mod_id) }
    end

    def self.download_official(mod_id)
      file = FileHelper.download(
        "https://mods.vintagestory.at/api/mod/#{mod_id}", max_file_size: 8.megabytes,
        tmp_file_name: "vsl-metadata", follow_redirect: true, read_timeout: 15
      )
      return unless file
      data = JSON.parse(file.read)
      from_api(data["mod"], mod_id) if data.is_a?(Hash) && data["statuscode"].to_i == 200 && data["mod"].is_a?(Hash)
    rescue OpenURI::HTTPError => e
      raise unless e.io.status.first.to_i == 404
    ensure
      file&.close!
    end
    private_class_method :download_official

    def self.versions_for(mod_id)
      known = Project.where(mod_id: mod_id).where.not(version: nil).order(:version).pluck(:version)
      return known if mod_id == "game"
      versions = from_library(mod_id)&.fetch("versions", nil)
      versions ||= Array(fetch_official(mod_id)&.dig("versions"))
      versions | known
    end

    def self.matching(scope, column, field, mod_id)
      scope.where(<<~SQL, mod_id)
        EXISTS (
          SELECT 1 FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(#{column}->'#{field}') = 'array' THEN #{column}->'#{field}' END
          ) AS ids(identifier)
          WHERE lower(ids.identifier) = ?
        )
      SQL
    end
    private_class_method :matching

    def self.build(asset_id:, name:, author:, logos:, description:, versions:, game_versions:)
      return unless asset_id.to_i.positive? && name.present?
      versions = versions.select { |v| v.is_a?(String) && GithubExport::SEGMENT.match?(v) }.uniq
      details = {
        "name" => name,
        "description" =>
          Nokogiri::HTML5.fragment(description.to_s).text.squish.truncate(420).presence,
        "official_url" => "https://mods.vintagestory.at/show/mod/#{asset_id.to_i}",
        "release" => versions.first,
        "versions" => versions.presence,
        "game_versions" => Array(game_versions).presence
      }.compact
      # Explicit nulls also distinguish a checked, unlisted field from older incomplete metadata.
      details.merge(
        "author" => author.presence,
        "logo" =>
          logos.find do |url|
            url.is_a?(String) && url.match?(%r{\Ahttps://(?:mods|moddbcdn)\.vintagestory\.at/}i)
          end
      )
    end
    private_class_method :build
  end
end
