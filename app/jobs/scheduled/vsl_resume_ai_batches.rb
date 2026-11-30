# frozen_string_literal: true

module ::Jobs
  class VslResumeAiBatches < ::Jobs::Scheduled
    every 10.minutes

    def execute(_args)
      return unless SiteSetting.vslocalization_enabled
      # Requeue the next pending key if Sidekiq stopped between saving and enqueueing.
      ::DiscourseVsLocalization::AiBatch
        .where(state: "running", updated_at: ..15.minutes.ago)
        .find_each(&:enqueue_next)
    end
  end
end
