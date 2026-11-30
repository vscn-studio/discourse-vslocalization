# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Localization contributor details" do
  let(:author) { Fabricate(:user) }
  let(:other) { Fabricate(:user) }
  let(:voter) { Fabricate(:user) }
  let(:project) do
    DiscourseVsLocalization::Project.create!(
      mod_id: "testmod",
      creator: author,
      source_language: "en",
      target_language: "zh-cn"
    )
  end
  let(:editor) { DiscourseVsLocalization::Editor.new(project, author) }
  let(:path) { "/l10n/contributors/#{author.id}" }
  let(:catalog) { "/l10n/catalog.json" }

  before do
    SiteSetting.vslocalization_enabled = true
    allow(Jobs).to receive(:enqueue).with(:vsl_fetch_mod_metadata, any_args)
  end

  it "ranks filtered contributors by net score then revisions, and allows one reversible vote by another member" do
    2.times { |i| editor.create!(key: "key#{i}", source: "Test", target: "") }
    DiscourseVsLocalization::Editor.new(project, other).create!(
      key: "third",
      source: "Test",
      target: ""
    )
    get catalog, params: { tab: "contributors" }
    expect(response.parsed_body.fetch("items").pluck("id")).to eq([author.id, other.id])
    get "#{path}.json"
    expect(response.parsed_body.fetch("votes")).to include("can_vote" => false, "score" => 0)
    put "#{path}/vote.json", params: { direction: "up" }
    expect(response).to have_http_status(:forbidden)
    sign_in(author)
    put "#{path}/vote.json", params: { direction: "up", voter_id: voter.id }
    expect(response).to have_http_status(:forbidden)
    sign_in(voter)
    put "/l10n/contributors/#{voter.id}/vote.json", params: { direction: "up" }
    expect(response).to have_http_status(:not_found)
    put "#{path}/vote.json", params: { direction: "bad" }
    expect(response).to have_http_status(:bad_request)
    2.times { put "#{path}/vote.json", params: { direction: "down" } }
    expect(response.parsed_body.fetch("votes")).to include("score" => -1, "mine" => -1, "down" => 1)
    get catalog, params: { tab: "contributors", q: project.mod_id }
    rows = response.parsed_body.fetch("items")
    expect(rows.pluck("id", "edits")).to eq([[other.id, 1], [author.id, 2]])
    get catalog, params: { tab: "contributors", sort: "contributions" }
    expect(response.parsed_body.fetch("items").pluck("id")).to eq([author.id, other.id])
    put "#{path}/vote.json", params: { direction: "up" }
    expect(response.parsed_body.fetch("votes")).to include(
      "score" => 1,
      "mine" => 1,
      "up" => 1,
      "down" => 0
    )
    sign_in(other)
    put "#{path}/vote.json", params: { direction: "down" }
    get "#{path}/voters.json"
    expect(response.parsed_body.fetch("items").pluck("username", "value")).to contain_exactly(
      [voter.username, 1],
      [other.username, -1]
    )
    get catalog, params: { tab: "contributors", contributor: author.username }
    expect(response.parsed_body.fetch("items").sole).to include("edits" => 2, "score" => 0)
    2.times { put "#{path}/vote.json", params: { direction: "none" } }
    expect(response.parsed_body.fetch("votes")).to include("score" => 1, "mine" => 0)
    project.destroy!
    get "#{path}.json"
    expect(response).to have_http_status(:not_found)
  end

  it "separates successful requests, attributed writes, review work and unattributed history" do
    sign_in(author)
    entry = editor.create!(key: "lamp", source: "Lamp", target: "")
    url = "/l10n/#{project.id}/entries/#{entry.id}"
    allow(DiscourseVsLocalization::AiSuggestion).to receive(:generate).and_return("灯", "油灯", "台灯")
    post "#{url}/suggest.json", params: { source: "Lamp", target: "" }
    first_id = response.parsed_body.fetch("suggestion_id")
    put "#{url}.json", params: { source: "Lamp", target: "灯", version: 1, suggestion_id: first_id }
    post "#{url}/suggest.json", params: { source: "Lamp", target: "灯" }
    revised_id = response.parsed_body.fetch("suggestion_id")
    put "#{url}.json",
        params: {
          source: "Lamp",
          target: "煤油灯",
          confirm: true,
          version: 2,
          suggestion_id: revised_id
        }
    post "#{url}/suggest.json", params: { source: "Lamp", target: "煤油灯" } # Unused request
    put "#{url}.json", params: { source: "Lamp!", target: "煤油灯", version: 3 }
    put "#{url}.json", params: { source: "Lamp!", target: "煤油灯", confirm: true, version: 4 }
    post "#{url}/restore.json", params: { version: 5, restore: 2 }
    put "#{url}.json", params: { source: "Lamp", target: "提灯", version: 6 }
    editor.create!(key: "axe", source: "Axe", target: "斧")
    prior = editor.create!(key: "old", source: "Old", target: "")
    prior = editor.change!(prior.id, version: 1, source: "Old", target: "旧")
    prior.revisions.last.update_column(:translation_origin, nil)
    batch = editor.create!(key: "bulk", source: "Bulk", target: "")
    batch = editor.change!(batch.id, version: 1, source: "Bulk", target: "批量", action: "ai")
    batch.revisions.last.update_column(:translation_origin, nil)
    file =
      Rack::Test::UploadedFile.new(
        StringIO.new('{"imported":"导入"}'),
        "application/json",
        true,
        original_filename: "zh-cn.json"
      )
    post "/l10n/#{project.id}/import.json", params: { file: file }
    expect(response).to have_http_status(:ok)
    get "#{path}.json"
    detail = response.parsed_body
    expect(detail.fetch("translation")).to eq(
      "known" => 5,
      "assisted" => 3,
      "unknown" => 1,
      "batch" => 1,
      "direct" => 1,
      "revised" => 1,
      "unlinked" => 2,
      "unlinked_proofreads" => 1,
      "suggestions" => 3,
      "ai_proofreads" => 2,
      "confirmations" => 2,
      "confirmations_with_edits" => 1
    )
    expect(detail.fetch("keys")).to eq(5)
    expect(detail.fetch("edits")).to eq(detail.fetch("actions").values.sum)
    expect(detail.dig("projects", "items").sole).to include(
      "project_id" => project.id,
      "keys" => 5,
      "edits" => detail["edits"]
    )
    expect(detail.to_s).not_to include("target_digest")
  end

  it "binds suggestion credit to its entry and requester and preserves it across an optimistic conflict" do
    sign_in(author)
    entry = editor.create!(key: "a", source: "A", target: "")
    second = editor.create!(key: "b", source: "B", target: "")
    entries = "/l10n/#{project.id}/entries"
    allow(DiscourseVsLocalization::AiSuggestion).to receive(:generate).and_return("甲")
    post "#{entries}/#{entry.id}/suggest.json", params: { source: "A", target: "" }
    values = {
      source: "A",
      target: "甲",
      version: 1,
      suggestion_id: response.parsed_body.fetch("suggestion_id")
    }
    put "#{entries}/#{second.id}.json", params: values
    expect(response).to have_http_status(:not_found)
    sign_in(other)
    put "#{entries}/#{entry.id}.json", params: values
    expect(response).to have_http_status(:not_found)
    put "#{entries}/#{entry.id}.json", params: values.except(:suggestion_id).merge(target: "乙")
    sign_in(author)
    put "#{entries}/#{entry.id}.json", params: values
    expect(response).to have_http_status(:conflict)
    put "#{entries}/#{entry.id}.json", params: values.merge(version: 2)
    expect(response).to have_http_status(:ok)
    put "#{entries}/#{entry.id}.json", params: values.merge(version: 3, target: "丙")
    expect(response).to have_http_status(:not_found)
    get "#{path}.json"
    expect(response.parsed_body.fetch("translation")).to include(
      "direct" => 1,
      "suggestions" => 1,
      "known" => 1
    )
  end
end
