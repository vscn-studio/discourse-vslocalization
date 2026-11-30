# frozen_string_literal: true

class AddVslAiPreferencesAndClaims < ActiveRecord::Migration[7.2]
  def change
    create_table :vsl_ai_preferences do |t|
      t.references :user, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.string :mode, null: false, default: "community"
      t.string :protocol, null: false, default: "openai"
      t.text :endpoint
      t.string :model_id
      t.text :encrypted_key
      t.text :prompt
      t.text :glossary
      t.timestamps
    end

    add_column :vsl_ai_batches, :claim_token, :string
    add_column :vsl_ai_batches, :claim_until, :datetime
    add_column :vsl_ai_batches, :last_error, :string
  end
end
