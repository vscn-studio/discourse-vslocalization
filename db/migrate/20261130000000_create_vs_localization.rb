# frozen_string_literal: true

class CreateVsLocalization < ActiveRecord::Migration[7.2]
  def change
    create_table :vsl_projects do |t|
      t.references :creator, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :mod_id, null: false
      t.string :source_language, null: false
      t.string :target_language, null: false
      t.jsonb :metadata, null: false, default: {}
      t.string :import_state, null: false, default: "pending"
      t.integer :total_count, null: false, default: 0
      t.integer :translated_count, null: false, default: 0
      t.integer :confirmed_count, null: false, default: 0
      t.timestamps
    end
    add_index :vsl_projects, :mod_id, unique: true

    create_table :vsl_entries do |t|
      t.references :project,
                   null: false,
                   index: false,
                   foreign_key: {
                     to_table: :vsl_projects,
                     on_delete: :cascade
                   }
      t.string :key, null: false, limit: 512
      t.text :source, null: false, default: ""
      t.text :target, null: false, default: ""
      t.boolean :confirmed, null: false, default: false
      t.integer :version, null: false, default: 1
      t.timestamps
    end
    add_index :vsl_entries, %i[project_id key], unique: true

    create_table :vsl_revisions do |t|
      t.references :entry,
                   null: false,
                   index: false,
                   foreign_key: {
                     to_table: :vsl_entries,
                     on_delete: :cascade
                   }
      t.references :user, foreign_key: { on_delete: :nullify }
      t.integer :version, null: false
      t.string :action, null: false
      t.jsonb :before, null: false, default: {}
      t.jsonb :after, null: false
      t.datetime :created_at, null: false
    end
    add_index :vsl_revisions, %i[entry_id version], unique: true
  end
end
