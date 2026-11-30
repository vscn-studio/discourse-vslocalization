# frozen_string_literal: true

class TrackVslTranslationOrigins < ActiveRecord::Migration[7.2]
  def change
    add_column :vsl_revisions, :translation_origin, :string
    create_table :vsl_ai_suggestion_uses do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.references :entry, null: false, foreign_key: { to_table: :vsl_entries, on_delete: :cascade }
      t.references :revision,
                   index: {
                     unique: true
                   },
                   foreign_key: {
                     to_table: :vsl_revisions,
                     on_delete: :cascade
                   }
      t.boolean :proofreading, null: false
      t.string :target_digest, null: false, limit: 64
      t.datetime :created_at, null: false
    end
  end
end
