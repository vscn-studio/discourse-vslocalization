# frozen_string_literal: true

# name: discourse-vslocalization
# about: Collaborative Vintage Story mod localization with translation review and revision history.
# version: 0.1.0
# authors: HansJack
# url: https://github.com/vscn-studio/discourse-vslocalization
# required_version: 2026.5.0

enabled_site_setting :vslocalization_enabled
register_asset "stylesheets/vslocalization.scss"
%w[
  language
  cubes
  pen-to-square
  circle-info
  clock-rotate-left
  wand-magic-sparkles
  cloud-arrow-up
  floppy-disk
  check
  rotate-left
  magnifying-glass
  plus
].each { |icon| register_svg_icon icon }

module ::DiscourseVsLocalization
  PLUGIN_NAME = "discourse-vslocalization"
end

require_relative "lib/discourse_vs_localization/engine"

after_initialize do
  on_enabled_change do |_old, enabled|
    if enabled
      DiscourseVsLocalization::Project
        .where(import_state: "pending")
        .find_each { |project| Jobs.enqueue(:vsl_import_languages, project_id: project.id) }
    end
  end
end
