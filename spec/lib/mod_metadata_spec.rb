# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseVsLocalization::ModMetadata do
  let(:project_class) { DiscourseVsLocalization::Project }

  before { SiteSetting.vslocalization_enabled = true }

  it "uses an exact local package identifier and its release, without fetching the official API" do
    unless defined?(DiscourseVsmod::CatalogEntry)
      skip "Requires the optional discourse-vsmod plugin"
    end
    SiteSetting.vsmod_enabled = true
    DiscourseVsmod::CatalogEntry.create!(
      asset_id: 321,
      api_mod_id: 77,
      content_digest: "test",
      payload: {
        name: "Mod Pack",
        author: "Mod Author",
        modidstrs: %w[pack PackTools],
        logo: "https://moddbcdn.vintagestory.at/pack.png"
      }
    )
    DiscourseVsmod::Project.create!(
      asset_id: 321,
      api_mod_id: 77,
      topic_id: 812,
      content_digest: "test",
      next_sync_at: Time.current,
      snapshot: {
        identifiers: %w[pack packtools],
        releases: [
          { identifier: "pack", version: "4.0" },
          { identifier: "PackTools", version: "2.1", game_versions: ["1.22.3"] },
          { identifier: "packtools", version: "2.0" }
        ]
      }
    )
    expect(FileHelper).not_to receive(:download)
    expect(Jobs).not_to receive(:enqueue).with(:vsl_fetch_mod_metadata, any_args)
    project =
      project_class.create!(mod_id: "packtools", source_language: "en", target_language: "zh-cn")
    expect(project.summary[:metadata]).to include(
      "name" => "Mod Pack",
      "author" => "Mod Author",
      "release" => "2.1",
      "game_versions" => ["1.22.3"],
      "logo" => "https://moddbcdn.vintagestory.at/pack.png",
      "official_url" => "https://mods.vintagestory.at/show/mod/321"
    )
    expect(described_class.from_library("packtool")).to be_nil
    expect(described_class.versions_for("packtools")).to eq(%w[2.1 2.0])
    project.update_column(
      :metadata,
      { "name" => "Old listing", "official_url" => project.metadata["official_url"] }
    )
    Jobs::VslFetchModMetadata.new.execute(project_id: project.id)
    expect(project.reload.metadata).to include("name" => "Mod Pack", "author" => "Mod Author")
  end

  it "uses the official asset ID and alternate cover when the local catalog has no match" do
    allow(described_class).to receive(:from_library).and_return(nil)
    allow(Jobs).to receive(:enqueue).with(:vsl_fetch_mod_metadata, any_args)
    project = project_class.create!(mod_id: "demo", source_language: "en", target_language: "zh-cn")
    data = {
      statuscode: 200,
      mod: {
        name: "Demo",
        author: "Author",
        assetid: 432,
        modid: 97,
        logofile: "",
        logofiledb: "https://moddbcdn.vintagestory.at/demo.png"
      }
    }
    file = Tempfile.new("vsl-spec")
    file.write(data.to_json)
    file.rewind
    expect(FileHelper).to receive(:download).with(
      "https://mods.vintagestory.at/api/mod/demo",
      anything
    ).and_return(file)
    Jobs::VslFetchModMetadata.new.execute(project_id: project.id)
    expect(project.reload.metadata).to include(
      "official_url" => "https://mods.vintagestory.at/show/mod/432",
      "logo" => "https://moddbcdn.vintagestory.at/demo.png"
    )
  end
end
