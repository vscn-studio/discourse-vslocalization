# frozen_string_literal: true

module ::Jobs
  class VslSyncRepository < ::Jobs::Scheduled
    every 15.minutes

    def execute(_args)
      ::DiscourseVsLocalization::RepositorySync.new.run
    end
  end
end
