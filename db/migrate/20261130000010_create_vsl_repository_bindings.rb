# frozen_string_literal: true

class CreateVslRepositoryBindings < ActiveRecord::Migration[7.2]
  def change
    create_table :vsl_repository_bindings do |t|
      t.references :project, null: false, index: { unique: true },
                   foreign_key: { to_table: :vsl_projects, on_delete: :cascade }
      t.string :directory, null: false
      t.string :version, null: false
      t.string :source_blob
      t.string :target_blob
      t.string :last_read_commit
      t.string :last_push_commit
      t.datetime :last_read_at
      t.boolean :missing, null: false, default: false
      t.jsonb :conflicts, null: false, default: {}
      t.string :last_error
      t.timestamps
    end
    add_column :vsl_entries, :repository_archived, :boolean, null: false, default: false
  end
end
