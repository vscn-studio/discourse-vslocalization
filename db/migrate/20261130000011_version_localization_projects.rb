# frozen_string_literal: true

class VersionLocalizationProjects < ActiveRecord::Migration[7.2]
  def up
    add_column :vsl_projects, :version, :string, limit: 100
    execute <<~SQL
      UPDATE vsl_projects p SET version = b.version
      FROM vsl_repository_bindings b WHERE b.project_id = p.id
    SQL
    remove_index :vsl_projects, :mod_id
    add_index :vsl_projects, %i[mod_id version], unique: true
    add_index :vsl_projects, :mod_id, unique: true, where: "version IS NULL", name: "vsl_unversioned_projects"
    execute <<~SQL
      UPDATE site_settings SET name = 'vslocalization_project_manager_groups'
      WHERE name = 'vslocalization_delete_project_allowed_groups'
        AND NOT EXISTS (SELECT 1 FROM site_settings WHERE name = 'vslocalization_project_manager_groups')
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Multiple versions of a mod may now have independent translations."
  end
end
