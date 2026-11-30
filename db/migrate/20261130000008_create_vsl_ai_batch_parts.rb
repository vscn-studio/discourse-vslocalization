# frozen_string_literal: true

class CreateVslAiBatchParts < ActiveRecord::Migration[7.2]
  def change
    create_table :vsl_ai_batch_parts do |t|
      t.references :ai_batch, null: false, foreign_key: { to_table: :vsl_ai_batches, on_delete: :cascade }
      t.bigint :next_entry_id
      t.bigint :last_entry_id, null: false
      t.bigint :single_entry_until_id
      t.string :claim_token
      t.datetime :claim_until
      t.timestamps
    end
  end
end
