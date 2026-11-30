# frozen_string_literal: true

require "open-uri"

module ::Jobs
  class VslFetchModMetadata < ::Jobs::Base
    def execute(args)
      return unless SiteSetting.vslocalization_enabled
      project = ::DiscourseVsLocalization::Project.find_by(id: args[:project_id])
      return unless project
      file =
        FileHelper.download(
          "https://mods.vintagestory.at/api/mod/#{project.mod_id}",
          max_file_size: 8.megabytes,
          tmp_file_name: "vsl-metadata",
          read_timeout: 15
        )
      return unless file
      data = JSON.parse(file.read)
      return unless data.is_a?(Hash) && data["statuscode"].to_i == 200 && data["mod"].is_a?(Hash)
      mod = data["mod"]
      release =
        Array(mod["releases"])
          .select { |r| r.is_a?(Hash) && r["modidstr"].to_s.downcase == project.mod_id }
          .max_by { |r| [r["created"].to_s, r["releaseid"].to_i] }
      logo = mod["logofile"].to_s
      project.update_columns(
        metadata: {
          "name" => mod["name"],
          "author" => mod["author"],
          "logo" => logo.match?(%r{\Ahttps://(?:mods|moddbcdn)\.vintagestory\.at/}i) ? logo : nil,
          "description" => Nokogiri::HTML5.fragment(mod["text"].to_s).text.squish.truncate(420),
          "official_url" => "https://mods.vintagestory.at/show/mod/#{mod["assetid"].to_i}",
          "release" => release&.dig("modversion"),
          "game_versions" => Array(release&.dig("tags"))
        }.compact
      )
    rescue OpenURI::HTTPError => e
      raise unless e.io.status.first.to_i == 404
    ensure
      file&.close!
    end
  end
end
