# frozen_string_literal: true

class AddIncludedToVslEntries < ActiveRecord::Migration[7.2]
  def change
    add_column :vsl_entries, :included, :boolean, null: false, default: true
  end
end
