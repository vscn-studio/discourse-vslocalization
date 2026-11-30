# frozen_string_literal: true

module ::Jobs
  class VslImportLanguages < ::Jobs::Base
    def execute(args)
      return unless SiteSetting.vslocalization_enabled
      project = ::DiscourseVsLocalization::Project.find_by(id: args[:project_id])
      ::DiscourseVsLocalization::Importer.run(project) if project
    end
  end
end
