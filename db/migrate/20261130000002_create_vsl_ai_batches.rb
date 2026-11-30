# frozen_string_literal: true

class CreateVslAiBatches < ActiveRecord::Migration[7.2]
  def change
    create_table :vsl_ai_batches do |t|
      t.references :project,
                   null: false,
                   index: {
                     unique: true
                   },
                   foreign_key: {
                     to_table: :vsl_projects,
                     on_delete: :cascade
                   }
      t.references :user, foreign_key: { on_delete: :nullify }
      t.string :state, null: false, default: "running"
      t.integer :total, null: false, default: 0
      t.integer :translated, null: false, default: 0
      t.integer :skipped, null: false, default: 0
      t.integer :failed, null: false, default: 0
      t.timestamps
    end
    add_reference :vsl_entries,
                  :ai_batch,
                  index: false,
                  foreign_key: {
                    to_table: :vsl_ai_batches,
                    on_delete: :nullify
                  }
    add_index :vsl_entries, %i[ai_batch_id id], where: "ai_batch_id IS NOT NULL"
  end
end
