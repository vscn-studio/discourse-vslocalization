# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Localization workspace bulk editing and key inclusion" do
  let(:owner) { Fabricate(:user) }
  let(:member) { Fabricate(:user) }
  let(:project) do
    DiscourseVsLocalization::Project.create!(
      mod_id: "demo", creator: owner, source_language: "en", target_language: "zh-cn"
    )
  end
  let(:entries) { "/l10n/#{project.id}/entries" }
  let(:editor) { DiscourseVsLocalization::Editor.new(project, owner) }

  before do
    SiteSetting.vslocalization_enabled = true
    allow(Jobs).to receive(:enqueue).with(:vsl_fetch_mod_metadata, any_args)
  end

  it "requires editor access and rolls back an invalid submission before confirming other drafts" do
    entry = editor.create!(key: "first", source: "First", target: "一")
    second = editor.create!(key: "second", source: "Second", target: "二")
    get "#{entries}.json"
    cutoff = response.parsed_body.fetch("reviewed_at")
    put "#{entries}/bulk.json", params: { mode: "confirm", reviewed_at: cutoff }
    expect(response).to have_http_status(:forbidden)
    get "#{entries}/added.json"
    expect(response).to have_http_status(:forbidden)
    sign_in(member)
    drafts = [
      { id: entry.id, version: 1, source: entry.source, target: "修订" },
      { id: second.id, version: 1, source: "", target: "" }
    ]
    put "#{entries}/bulk.json", params: { mode: "confirm", reviewed_at: cutoff, drafts: drafts }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(entry.reload).to have_attributes(target: "一", version: 1, confirmed: false)
    expect(entry.revisions.count).to eq(1)
    expect(project.reload.confirmed_count).to eq(0)
  end

  it "limits inclusion to managers, preserves history and counts, and never offers imported keys for selection" do
    sign_in(member)
    post "#{entries}.json", params: { key: "community", source: "Source", target: "", included: true }
    entry = project.entries.find(response.parsed_body.dig("entry", "id"))
    expect(entry.included?).to be(false)
    url = "#{entries}/#{entry.id}"
    get "#{entries}.json"
    expect(response.parsed_body).to include("total_results" => 0, "can_manage_keys" => false)
    get "#{entries}/added.json"
    expect(response).to have_http_status(:forbidden)
    put "#{url}/inclusion.json", params: { included: true, version: 1 }
    expect(response).to have_http_status(:forbidden)
    get "#{url}/history.json"
    expect(response).to have_http_status(:forbidden)
    put "#{url}.json", params: { source: "Source", target: "绕过", version: 1 }
    expect(response).to have_http_status(:not_found)
    file = Rack::Test::UploadedFile.new(
      StringIO.new('{"community":"译文","upstream":"模组译文"}'), "application/json", true, original_filename: "zh-cn.json"
    )
    post "/l10n/#{project.id}/import.json", params: { file: file }
    expect(project.reload.summary).to include(total: 1, translated: 1, confirmed: 0)
    expect(entry.reload).to have_attributes(included: false, target: "译文")

    sign_in(owner)
    editor.create!(key: "mine", source: "Mine", target: "")
    get "#{entries}/added.json", params: { username: member.username }
    expect(response.parsed_body.fetch("items").sole).to include("id" => entry.id, "added_by" => member.username)
    imported = project.entries.find_by!(key: "demo:upstream")
    put "#{entries}/#{imported.id}/inclusion.json", params: { version: 1, included: false }
    expect(response).to have_http_status(:not_found)
    put "#{url}/inclusion.json", params: { version: 1, included: true }
    expect(response).to have_http_status(:conflict)
    2.times { put "#{url}/inclusion.json", params: { version: 2, included: true } }
    expect(project.reload.summary).to include(total: 3, translated: 2)
    sign_in(member)
    put "#{url}.json", params: { source: "Source", target: "译文", version: 3, confirm: true }
    group = Fabricate(:group)
    group.add(member)
    SiteSetting.vslocalization_delete_project_allowed_groups = "1|#{group.id}"
    put "#{url}/inclusion.json", params: { version: 4, included: false }
    expect(response).to have_http_status(:ok)
    expect(project.reload.summary).to include(total: 2, translated: 1, confirmed: 0)
    sign_in(Fabricate(:admin))
    put "#{url}/inclusion.json", params: { version: 5, included: true }
    expect(project.reload.summary).to include(total: 3, translated: 2, confirmed: 1)
    expect(entry.revisions.order(:version).pluck(:action)).to eq(%w[create import include confirm exclude include])
    post "#{url}/restore.json", params: { version: 6, restore: 5 }
    expect(entry.reload).to have_attributes(included: true, confirmed: true, target: "译文")
  end

  it "confirms all pages once, skips blank and newer work, and saves independent edits with suggestion attribution" do
    owner
    sign_in(member)
    30.times { |i| editor.create!(key: "saved-#{i}", source: "Source", target: "译文") }
    blank = editor.create!(key: "untranslated", source: "Blank", target: "")
    late = editor.create!(key: "late", source: "Before", target: "原稿")
    mine = editor.create!(key: "mine", source: "Mine", target: "")
    stale = editor.create!(key: "stale", source: "Other", target: "")
    get "#{entries}.json", params: { q: "mine" }
    cutoff = response.parsed_body.fetch("reviewed_at")
    suggestion = DiscourseVsLocalization::AiSuggestionUse.record!(mine, member, "", "建议")
    editor.change!(late.id, version: 1, source: "Newer", target: "新稿")
    editor.change!(stale.id, version: 1, source: "Other", target: "他人的")
    drafts = [
      { id: mine.id, version: 1, source: "Mine", target: "建议", suggestion_id: suggestion.id },
      { id: stale.id, version: 1, source: "Other", target: "不覆盖" }
    ]
    put "#{entries}/bulk.json", params: { mode: "save", drafts: drafts }
    expect(response.parsed_body).to include("saved" => [mine.id], "confirmed" => 0)
    expect(response.parsed_body.fetch("conflicts").sole).to include("id" => stale.id, "target" => "他人的")
    expect(mine.reload.confirmed).to be(false)
    expect(suggestion.reload.revision).to have_attributes(user_id: member.id, translation_origin: "suggestion")
    confirm = { mode: "confirm", reviewed_at: cutoff, drafts: [drafts.last] }
    2.times do |attempt|
      put "#{entries}/bulk.json", params: confirm
      expect(response.parsed_body.fetch("confirmed")).to eq(attempt.zero? ? 30 : 0)
    end
    expect(project.reload.confirmed_count).to eq(30)
    expect([blank, late, mine, stale].map { |entry| entry.reload.confirmed? }).to eq([false] * 4)
    expect(DiscourseVsLocalization::Revision.where(user: member, action: "confirm").count).to eq(30)
    get "#{entries}.json"
    put "#{entries}/bulk.json", params: { mode: "confirm", reviewed_at: response.parsed_body.fetch("reviewed_at") }
    expect(response.parsed_body.fetch("confirmed")).to eq(3)
    expect(project.reload.summary).to include(total: 34, translated: 33, confirmed: 33)
  end

  it "excludes unselected keys from AI work, bulk changes and cross-project edits" do
    sign_in(member)
    pending = DiscourseVsLocalization::Editor.new(project, member).create!(key: "pending", source: "P", target: "")
    active = editor.create!(key: "active", source: "A", target: "")
    foreign_project = DiscourseVsLocalization::Project.create!(mod_id: "other", creator: member, source_language: "en", target_language: "zh-cn")
    foreign = DiscourseVsLocalization::Editor.new(foreign_project, member).create!(key: "f", source: "F", target: "")
    drafts = [pending, foreign, active].map { |e| { id: e.id, version: 1, source: e.source, target: "译" } }
    get "#{entries}.json"
    put "#{entries}/bulk.json", params: { mode: "confirm", reviewed_at: response.parsed_body.fetch("reviewed_at"), drafts: drafts }
    expect(response.parsed_body).to include("saved" => [active.id], "confirmed" => 1, "unavailable" => [pending.id, foreign.id])
    expect(foreign.reload.version).to eq(1)
    work = editor.create!(key: "work", source: "W", target: "")
    allow(Jobs).to receive(:enqueue).with(:vsl_translate_entry, any_args)
    batch = DiscourseVsLocalization::AiBatch.start!(project, owner)
    expect(batch.pending_entries.pluck(:id)).to eq([work.id])
    allow(DiscourseVsLocalization::AiSuggestion).to receive(:unavailable_reason).and_return(nil)
    allow(DiscourseVsLocalization::AiSuggestion).to receive(:generate_batch) do
      editor.set_included!(work.id, version: 1, included: false)
      { work.id => "迟到" }
    end
    batch.process!(work.id)
    expect(batch.reload).to have_attributes(state: "completed", skipped: 1, translated: 0)
    expect(work.reload.target).to be_empty
  end
end
