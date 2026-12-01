# frozen_string_literal: true

module ::DiscourseVsLocalization
  module SiteSettingLabels
    def humanized_names(name)
      return super unless name.to_s.start_with?("vslocalization_")
      I18n.t("vsl.settings.#{name}")
    end
  end
end
