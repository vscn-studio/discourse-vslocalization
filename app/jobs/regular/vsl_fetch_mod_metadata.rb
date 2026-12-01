# frozen_string_literal: true

require "open-uri"

module ::Jobs
  class VslFetchModMetadata < ::Jobs::Base
    def execute(args)
      return unless SiteSetting.vslocalization_enabled
      project = ::DiscourseVsLocalization::Project.find_by(id: args[:project_id])
      return if !project || project.base_game?
      cached = ::DiscourseVsLocalization::ModMetadata.from_library(project.mod_id)
      if cached
        project.update_column(:metadata, cached)
        return
      end
      file =
        FileHelper.download(
          "https://mods.vintagestory.at/api/mod/#{project.mod_id}",
          max_file_size: 8.megabytes,
          tmp_file_name: "vsl-metadata",
          follow_redirect: true,
          read_timeout: 15
        )
      return unless file
      data = JSON.parse(file.read)
      return unless data.is_a?(Hash) && data["statuscode"].to_i == 200 && data["mod"].is_a?(Hash)
      metadata = ::DiscourseVsLocalization::ModMetadata.from_api(data["mod"], project.mod_id)
      project.update_column(:metadata, metadata) if metadata
    rescue OpenURI::HTTPError => e
      raise unless e.io.status.first.to_i == 404
    ensure
      file&.close!
    end
  end
end
