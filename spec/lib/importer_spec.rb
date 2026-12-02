# frozen_string_literal: true

require "rails_helper"
require "zip"

RSpec.describe DiscourseVsLocalization::Importer do
  it "imports a real ZIP atomically, preserves extensions and never counts imports as human confirmations" do
    user = Fabricate(:user)
    allow(Jobs).to receive(:enqueue).with(:vsl_fetch_mod_metadata, any_args)
    project =
      DiscourseVsLocalization::Project.create!(
        mod_id: "demo",
        creator: user,
        source_language: "en",
        target_language: "zh-cn"
      )
    editor = DiscourseVsLocalization::Editor.new(project, user)
    manual = editor.create!(key: "existing", source: "Manual source", target: "手工")
    editor.change!(
      manual.id,
      version: 1,
      source: manual.source,
      target: manual.target,
      confirm: true
    )
    Tempfile.create(%w[vsl-spec .zip]) do |file|
      Zip::OutputStream.open(file.path) do |zip|
        zip.put_next_entry("assets/demo/lang/en.json")
        zip.write(<<~'JSON')
          {
            // Inventory labels
            "demo:existing": "Upstream",
            "game:box": "Box",
            "lamp": "Earlier",
            "lamp": "Lamp",
          }
        JSON
        {
          "assets/demo/lang/zh-CN.json" => {
            "existing" => "上游译文",
            "demo:lamp" => "灯",
            "extra" => "扩展"
          },
          "assets/game/lang/config/worldconfig-en.json" => {
            "weather" => "Weather"
          },
          "settings/en.json" => {
            "ignored" => "Not a language file"
          },
          "assets/demo/lang/fr.json" => {
            "ignored" => "Autre"
          }
        }.each do |name, values|
          zip.put_next_entry(name)
          zip.write(values.to_json)
        end
      end
      file.rewind
      upload = ActionDispatch::Http::UploadedFile.new(tempfile: file, filename: "demo.zip")
      2.times { described_class.run(project.reload, user, upload) }
    end
    expect(project.reload.summary).to include(
      total: 5,
      translated: 3,
      confirmed: 1,
      import_state: "ready"
    )
    expect(manual.reload.snapshot).to include(
      "source" => "Manual source",
      "target" => "手工",
      "confirmed" => true
    )
    expect(manual.revisions.count).to eq(2)
    expect(manual.explicit_key_prefix).to be(true)
    lamp = project.entries.find_by!(key: "demo:lamp")
    expect(lamp.source).to eq("Lamp")
    expect(lamp.explicit_key_prefix).to be(true)
    expect(lamp.revisions.sole.after["target"]).to eq("灯")
    weather = project.entries.find_by!(key: "game:weather")
    expect(weather.explicit_key_prefix).to be(false)
    expect(weather.revisions.sole.user_id).to eq(user.id)
    expect(project.entries.find_by!(key: "demo:extra").source).to eq("")
  end

  it "rolls back earlier batches when a later key is invalid" do
    user = Fabricate(:user)
    allow(Jobs).to receive(:enqueue).with(:vsl_fetch_mod_metadata, any_args)
    project =
      DiscourseVsLocalization::Project.create!(
        mod_id: "demo",
        source_language: "en",
        target_language: "zh-cn"
      )
    Tempfile.create(%w[vsl-batch .json]) do |file|
      rows = (1..250).to_h { |n| ["key-#{n}", n.to_s] }
      file.write(rows.merge("x" * 513 => "Invalid key").to_json)
      file.flush
      upload = ActionDispatch::Http::UploadedFile.new(tempfile: file, filename: "en.json")
      expect { described_class.run(project, user, upload) }.to raise_error(
        ActiveRecord::RecordInvalid
      )
    end
    expect(project.reload.total_count).to eq(0)
    expect(project.entries).to be_empty
    expect(project.import_state).to eq("awaiting_upload")
  end
end
