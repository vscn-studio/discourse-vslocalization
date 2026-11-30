# frozen_string_literal: true

module ::Jobs
  class VslTranslateEntry < ::Jobs::Base
    def execute(args)
      batch = ::DiscourseVsLocalization::AiBatch.find_by(id: args[:batch_id], state: "running")
      batch&.process!(args[:part_start_id] || args[:entry_id], args[:part_id])
    end
  end
end
