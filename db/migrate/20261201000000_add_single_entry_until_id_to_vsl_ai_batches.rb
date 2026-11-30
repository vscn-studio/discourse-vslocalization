# frozen_string_literal: true

class AddSingleEntryUntilIdToVslAiBatches < ActiveRecord::Migration[7.2]
  def change
    add_column :vsl_ai_batches, :single_entry_until_id, :bigint
  end
end
