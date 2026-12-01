# frozen_string_literal: true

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
      metadata = ::DiscourseVsLocalization::ModMetadata.fetch_official(project.mod_id)
      project.update_column(:metadata, metadata) if metadata
    end
  end
end
