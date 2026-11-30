# frozen_string_literal: true

module ::Jobs
  class VslResumeAiBatches < ::Jobs::Scheduled
    every 1.minute

    def execute(_args)
      return unless SiteSetting.vslocalization_enabled
      # Requeue the next pending key if Sidekiq stopped between saving and enqueueing.
      ::DiscourseVsLocalization::AiBatch
        .where(state: "running", updated_at: ..1.minute.ago)
        .where("claim_until IS NULL OR claim_until <= ?", Time.current)
        .find_each(&:enqueue_next)
    end
  end
end
