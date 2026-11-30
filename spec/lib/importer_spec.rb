# frozen_string_literal: true

require "rails_helper"
require "zip"

RSpec.describe DiscourseVsLocalization::Importer do
  it "imports a real ZIP atomically, preserves extensions and never counts imports as human confirmations" do
    user = Fabricate(:user)
    allow(Jobs).to receive(:enqueue).with(:vsl_import_languages, any_args)
    project =
      DiscourseVsLocalization::Project.create!(
        mod_id: "demo",
        source_language: "en",
        target_language: "zh-cn"
      )
    editor = DiscourseVsLocalization::Editor.new(project, user)
    editor.create!(key: "existing", source: "Manual source", target: "手工")
    archive = DiscourseVsLocalization::ModArchive
    allow(archive).to receive(:lookup).with("demo").and_return(
      [{ "name" => "Demo" }, "https://moddbcdn.vintagestory.at/demo.zip"]
    )
    Tempfile.create(%w[vsl-spec .zip]) do |file|
      Zip::OutputStream.open(file.path) do |zip|
        {
          "assets/demo/lang/en.json" => {
            "existing" => "Upstream",
            "lamp" => "Lamp",
            "game:box" => "Box"
          },
          "assets/demo/lang/zh-CN.json" => {
            "lamp" => "灯",
            "extra" => "扩展"
          },
          "assets/game/lang/config/worldconfig-en.json" => {
            "weather" => "Weather"
          },
          "assets/demo/lang/fr.json" => {
            "ignored" => "Autre"
          }
        }.each do |name, values|
          zip.put_next_entry(name)
          zip.write(values.to_json)
        end
      end
      allow(archive).to receive(:download).and_yield(file)
      2.times { described_class.run(project.reload) }
    end
    expect(project.reload.summary).to include(
      total: 5,
      translated: 3,
      confirmed: 0,
      import_state: "ready"
    )
    expect(project.entries.find_by!(key: "demo:existing").source).to eq("Manual source")
    expect(project.entries.find_by!(key: "demo:lamp").revisions.sole.after["target"]).to eq("灯")
    expect(project.entries.find_by!(key: "game:weather").revisions.sole.user_id).to eq(
      Discourse::SYSTEM_USER_ID
    )
    expect(project.entries.find_by!(key: "demo:extra").source).to eq("")
  end
end
