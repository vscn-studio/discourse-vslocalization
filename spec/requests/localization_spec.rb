# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Vintage Story localization" do
  let(:user) { Fabricate(:user) }
  let(:projects) { DiscourseVsLocalization::Project }

  before do
    SiteSetting.vslocalization_enabled = true
    SiteSetting.vslocalization_source_language = "en"
    SiteSetting.vslocalization_target_language = "zh-cn"
    allow(Jobs).to receive(:enqueue).and_call_original
    allow(Jobs).to receive(:enqueue).with(:vsl_import_languages, any_args)
  end

  it "creates one independent project per normalized mod ID, with its original language pair" do
    sign_in(user)
    expect { post "/l10n/projects.json", params: { mod_id: " CarryOn " } }.to change(
      projects,
      :count
    ).by(1).and not_change(Topic, :count).and not_change(Category, :count)
    expect(response).to have_http_status(:created)
    id = response.parsed_body.dig("project", "id")
    SiteSetting.vslocalization_target_language = "fr"
    post "/l10n/projects.json", params: { mod_id: "carryon" }
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body["project_id"]).to eq(id)
    expect(projects.find(id).target_language).to eq("zh-cn")
    post "/l10n/projects.json", params: { mod_id: "carryon@1.2.3" }
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it "keeps history, progress, conflicts, restoration and contributor searches consistent" do
    sign_in(user)
    post "/l10n/projects.json", params: { mod_id: "carryon" }
    path = "/l10n/#{response.parsed_body.dig("project", "id")}/entries"
    post "#{path}.json", params: { key: "help", source: "Carry {0}", target: "" }
    expect(response).to have_http_status(:created)
    entry = response.parsed_body.fetch("entry")
    expect(entry["key"]).to eq("carryon:help")
    entry_url = "#{path}/#{entry["id"]}"
    values = { source: "Carry {0}", target: "搬运 {0}", confirm: true, version: 1 }
    put "#{entry_url}.json", params: values
    expect(response.parsed_body.fetch("project")).to include("progress" => 100, "translated" => 1)
    put "#{entry_url}.json", params: values.merge(target: "过时的编辑")
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body.dig("entry", "version")).to eq(2)
    get "/l10n/catalog.json", params: { tab: "completed", progress: "full", q: "carry" }
    expect(response.parsed_body["total_results"]).to eq(1)
    put "#{entry_url}.json", params: values.merge(version: 2, confirm: false, target: "拿起 {0}")
    expect(response.parsed_body.dig("project", "progress")).to eq(0)
    post "#{entry_url}/restore.json", params: { version: 3, restore: 2 }
    expect(response.parsed_body.fetch("entry")).to include(
      "version" => 4,
      "confirmed" => true,
      "target" => "搬运 {0}"
    )
    get "#{entry_url}/history.json"
    expect(response.parsed_body.fetch("items").pluck("action")).to eq(
      %w[restore edit confirm create]
    )
    get "/l10n/catalog.json",
        params: {
          tab: "contributors",
          contributor: user.username,
          q: "carry"
        }
    expect(response.parsed_body.fetch("items").first).to include(
      "username" => user.username,
      "edits" => 4,
      "mods" => 1
    )
    get "#{path}.json", params: { state: "untranslated" }
    expect(response.parsed_body["items"]).to be_empty
    post "#{path}.json", params: { key: "carryon:help", source: "Another", target: "" }
    expect(response.status).to eq(400)
  end

  it "permits guest browsing and protects every write and AI endpoint" do
    project = projects.create!(mod_id: "example", source_language: "en", target_language: "zh-cn")
    path = "/l10n/#{project.id}/entries"
    get "#{path}.json"
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["can_edit"]).to be(false)
    [
      [:post, "/l10n/projects"],
      [:post, path],
      [:put, "#{path}/1"],
      [:post, "#{path}/1/restore"],
      [:post, "#{path}/1/suggest"],
      [:post, "/l10n/#{project.id}/import"]
    ].each do |method, url|
      public_send(method, "#{url}.json")
      expect(response.status).to eq(403)
    end
  end
end
