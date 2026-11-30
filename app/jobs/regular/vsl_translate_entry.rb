# frozen_string_literal: true

module ::Jobs
  class VslTranslateEntry < ::Jobs::Base
    def execute(args)
      DistributedMutex.synchronize("vsl-translate-#{args[:batch_id]}", validity: 10.minutes.to_i) do
        batch = ::DiscourseVsLocalization::AiBatch.find_by(id: args[:batch_id], state: "running")
        entry = batch&.pending_entries&.find_by(id: args[:entry_id])
        batch.process!(entry) if entry
      end
    rescue ActiveRecord::RecordNotFound
      # Deleting a project also removes its batch while a model request can still be in flight.
      raise if ::DiscourseVsLocalization::AiBatch.exists?(args[:batch_id])
    end
  end
end
