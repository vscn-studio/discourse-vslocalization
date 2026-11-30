# frozen_string_literal: true

module ::Jobs
  class VslResumeAiBatches < ::Jobs::Scheduled
    every 1.minute

    def execute(_args)
      return unless SiteSetting.vslocalization_enabled
      ::DiscourseVsLocalization::AiBatch.where(state: "running").find_each do |batch|
        batch.enqueue_next(stalled_only: true)
      end
    end
  end
end
