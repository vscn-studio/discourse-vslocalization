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
  list-check
  ellipsis
  vote-up
  vote-up-filled
  arrow-up
  cubes
  pen-to-square
  circle-info
  arrow-up-right-from-square
  clock-rotate-left
  wand-magic-sparkles
  gear
  stop
  cloud-arrow-up
  floppy-disk
  check
  rotate-left
  magnifying-glass
  plus
  file-import
  trash-can
].each { |icon| register_svg_icon icon }

module ::DiscourseVsLocalization
  PLUGIN_NAME = "discourse-vslocalization"
end

require_relative "lib/discourse_vs_localization/engine"

after_initialize do
  reloadable_patch { SiteSetting.singleton_class.prepend(DiscourseVsLocalization::SiteSettingLabels) }
end
