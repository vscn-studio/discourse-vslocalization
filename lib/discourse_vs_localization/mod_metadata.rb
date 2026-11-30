# frozen_string_literal: true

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
      release = Array(snapshot["releases"]).find { |r| r["identifier"].to_s.casecmp?(mod_id) }
      build(
        asset_id: asset_id,
        name: row["name"].presence || snapshot["name"],
        author: row["author"].presence || snapshot["author"],
        logos: [row["logo"], snapshot["logo"]],
        description: row["summary"].presence || snapshot["description_cooked"],
        version: release&.dig("version"),
        game_versions: release&.dig("game_versions")
      )
    end

    def self.from_api(mod, mod_id)
      release =
        Array(mod["releases"])
          .select { |r| r.is_a?(Hash) && r["modidstr"].to_s.casecmp?(mod_id) }
          .max_by { |r| [r["created"].to_s, r["releaseid"].to_i] }
      build(
        asset_id: mod["assetid"],
        name: mod["name"],
        author: mod["author"],
        logos: [mod["logofile"], mod["logofiledb"]],
        description: mod["text"],
        version: release&.dig("modversion"),
        game_versions: release&.dig("tags")
      )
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

    def self.build(asset_id:, name:, author:, logos:, description:, version:, game_versions:)
      return unless asset_id.to_i.positive? && name.present?
      details = {
        "name" => name,
        "description" =>
          Nokogiri::HTML5.fragment(description.to_s).text.squish.truncate(420).presence,
        "official_url" => "https://mods.vintagestory.at/show/mod/#{asset_id.to_i}",
        "release" => version.presence,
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
