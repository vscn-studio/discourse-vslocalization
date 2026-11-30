# frozen_string_literal: true

class AddSingleEntryUntilIdToVslAiBatches < ActiveRecord::Migration[7.2]
  def change
    # Sites that ran the original 20261201000000 migration already have this column.
    add_column :vsl_ai_batches, :single_entry_until_id, :bigint, if_not_exists: true
  end
end
