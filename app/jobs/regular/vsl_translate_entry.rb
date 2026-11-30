# frozen_string_literal: true

module ::Jobs
  class VslTranslateEntry < ::Jobs::Base
    def execute(args)
      batch = ::DiscourseVsLocalization::AiBatch.find_by(id: args[:batch_id], state: "running")
      batch&.process!(args[:entry_id])
    end
  end
end
