# frozen_string_literal: true

class AddExplicitKeyPrefixToVslEntries < ActiveRecord::Migration[7.2]
  def change
    add_column :vsl_entries, :explicit_key_prefix, :boolean, null: false, default: false
  end
end
