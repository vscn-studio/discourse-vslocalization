# frozen_string_literal: true

class UseManualVsLanguageImports < ActiveRecord::Migration[7.2]
  def up
    change_column_default :vsl_projects, :import_state, from: "pending", to: "awaiting_upload"
    execute <<~SQL
      UPDATE vsl_projects SET import_state = 'awaiting_upload'
      WHERE import_state IN ('pending', 'failed', 'not_found', 'empty')
    SQL
  end

  def down
    change_column_default :vsl_projects, :import_state, from: "awaiting_upload", to: "pending"
    execute "UPDATE vsl_projects SET import_state = 'pending' WHERE import_state = 'awaiting_upload'"
  end
end
