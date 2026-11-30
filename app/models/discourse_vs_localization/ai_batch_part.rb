# frozen_string_literal: true

module ::DiscourseVsLocalization
  class AiBatchPart < ActiveRecord::Base
    self.table_name = "vsl_ai_batch_parts"
    belongs_to :ai_batch

    def self.partition!(batch, concurrency)
      return if concurrency <= 1

      sizes = batch.pending_entries.order(:id).pluck(
        :id, Arel.sql("octet_length(key) + octet_length(source)")
      )
      starts = []
      count = bytes = 0
      sizes.each do |id, size|
        if count.zero? || count == AiBatch::MAX_ENTRIES_PER_REQUEST ||
             bytes + size > AiBatch::MAX_TEXT_BYTES_PER_REQUEST
          starts << id
          count = bytes = 0
        end
        count += 1
        bytes += size
      end
      return if starts.size < 2

      # Cut only at request boundaries so parallelism does not multiply small model calls.
      workers = [concurrency, starts.size].min
      boundaries = workers.times.map { |i| starts[i * starts.size / workers] }
      boundaries << sizes.last.first + 1
      insert_all!(
        boundaries.each_cons(2).map do |first, following|
          { ai_batch_id: batch.id, next_entry_id: first, last_entry_id: following - 1 }
        end
      )
    end
  end
end
