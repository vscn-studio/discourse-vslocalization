# frozen_string_literal: true

module ::DiscourseVsLocalization
  class Engine < ::Rails::Engine
    engine_name PLUGIN_NAME
    isolate_namespace DiscourseVsLocalization
    config.autoload_paths << File.join(config.root, "lib")
  end
end
