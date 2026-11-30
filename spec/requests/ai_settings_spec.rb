# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Localization AI settings and recovery" do
  let(:owner) { Fabricate(:user) }
  let(:other) { Fabricate(:user) }
  let(:preferences) { DiscourseVsLocalization::AiPreference }
  let(:ai) { DiscourseVsLocalization::AiSuggestion }
  let(:provider) { DiscourseVsLocalization::PersonalAi }
  let(:project) do
    DiscourseVsLocalization::Project.create!(
      mod_id: "demo",
      source_language: "en",
      target_language: "zh-cn"
    )
  end
  let(:editor) { DiscourseVsLocalization::Editor.new(project, owner) }
  let(:entry) { editor.create!(key: "lamp", source: "Lamp", target: "") }
  let(:settings_url) { "/l10n/ai-settings" }
  let(:batch_url) { "/l10n/#{project.id}/ai-batch" }
  let(:personal) do
    {
      mode: "personal",
      protocol: "openai",
      endpoint: "https://example.org/v1",
      model_id: "my-model",
      api_key: "test-key-for-owner",
      prompt: "Use game terms",
      glossary: "Lamp = 灯"
    }
  end
  let(:jobs) { [] }

  before do
    SiteSetting.vslocalization_enabled = true
    SiteSetting.vslocalization_ai_enabled = true
    allow(ai).to receive(:community_enabled?).and_return(false)
    allow(Jobs).to receive(:enqueue).with(:vsl_fetch_mod_metadata, any_args)
    allow(Jobs).to receive(:enqueue).with(:vsl_translate_entry, any_args) { |_, args| jobs << args }
  end

  it "defaults to community AI and isolates settings, saved keys and unsaved connection tests" do
    get "#{settings_url}.json"
    expect(response).to have_http_status(:forbidden)
    sign_in(owner)
    get "#{settings_url}.json"
    expect(response.parsed_body.fetch("preference")).to include(
      "mode" => "community",
      "has_api_key" => false
    )
    expect(preferences.count).to eq(0)
    expect(provider).to receive(:complete) do |draft, _system, _content|
      expect(draft).to have_attributes(user_id: owner.id, api_key: personal[:api_key])
      "OK"
    end
    post "#{settings_url}/test.json", params: { preference: personal }
    expect(response.parsed_body).to eq("success" => true)
    expect(preferences.count).to eq(0)

    put "#{settings_url}.json",
        params: {
          preference: personal.merge(user_id: other.id),
          user_id: other.id
        }
    expect(response).to have_http_status(:no_content)
    saved = preferences.sole
    expect(saved).to have_attributes(user_id: owner.id, api_key: personal[:api_key])
    expect(saved.encrypted_key).not_to include(personal[:api_key])
    get "#{settings_url}.json"
    data = response.parsed_body.fetch("preference")
    expect(data).to include("has_api_key" => true, "mode" => "personal", "model_id" => "my-model")
    expect(data.keys).not_to include("api_key", "encrypted_key")
    expect(response.body).not_to include(personal[:api_key])
    put "#{settings_url}.json",
        params: {
          preference: personal.merge(endpoint: "https://another.example/v1", api_key: "")
        }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(provider).not_to receive(:complete)
    post "#{settings_url}/test.json",
         params: {
           preference: personal.merge(protocol: "anthropic", api_key: "")
         }
    expect(response).to have_http_status(:unprocessable_entity)
    put "#{settings_url}.json",
        params: {
          preference: personal.merge(model_id: "updated", api_key: "")
        }
    expect(response).to have_http_status(:no_content)
    expect(saved.reload).to have_attributes(model_id: "updated", api_key: personal[:api_key])
    sign_in(other)
    get "#{settings_url}.json", params: { user_id: owner.id }
    expect(response.parsed_body.fetch("preference")).to include(
      "mode" => "community",
      "has_api_key" => false
    )
    expect(response.body).not_to include("example.org")
  end

  it "uses the selected model for suggestions and bulk translation and observes the site switch" do
    sign_in(owner)
    put "#{settings_url}.json", params: { preference: personal }
    allow(SiteSetting).to receive(:vslocalization_ai_glossary).and_return("Axe = 斧")
    expect(provider).to receive(:complete).twice do |preference, system, content|
      expect(preference).to have_attributes(user_id: owner.id, model_id: "my-model")
      expect(system).to include("Axe = 斧", "Lamp = 灯", "Use game terms", "en to zh-cn")
      expect(JSON.parse(content)).to include("key" => "demo:lamp", "source" => "Lamp")
      "灯"
    end
    url = "/l10n/#{project.id}/entries"
    post "#{url}/#{entry.id}/suggest.json", params: { source: "Lamp", target: "" }
    expect(response.parsed_body).to include("suggestion" => "灯", "suggestion_id" => be_a(Integer))
    expect(entry.reload.target).to be_empty
    post "#{batch_url}.json"
    sign_in(other)
    get "#{url}.json"
    expect(response.parsed_body["ai_enabled"]).to be(false)
    Jobs::VslTranslateEntry.new.execute(jobs.shift)
    expect(entry.reload.target).to eq("灯")
    expect(entry.revisions.order(:version).last.user_id).to eq(owner.id)
    sign_in(owner)
    SiteSetting.vslocalization_ai_enabled = false
    post "#{settings_url}/test.json", params: { preference: { mode: "personal" } }
    expect(response).to have_http_status(:service_unavailable)
    SiteSetting.vslocalization_ai_enabled = true
    put "#{settings_url}.json", params: { preference: { mode: "community" } }
    allow(ai).to receive(:community_enabled?).and_return(true)
    get "#{url}.json"
    expect(response.parsed_body["ai_enabled"]).to be(true)
  end

  it "recovers an unclaimed legacy batch at 0/1235 only for its owner and handles a duplicate worker" do
    sign_in(owner)
    project.entries.insert_all!(
      1235.times.map { |i| { key: "demo:key-#{i}", source: "Text", target: "" } }
    )
    project.update!(total_count: 1235)
    SiteSetting.vslocalization_community_ai_bulk_enabled = true
    allow(ai).to receive(:community_enabled?).and_return(true)
    post "#{batch_url}.json"
    batch = DiscourseVsLocalization::AiBatch.find(response.parsed_body.dig("batch", "id"))
    batch.update_column(:updated_at, 1.hour.ago)
    callbacks = []
    allow(Scheduler::Defer).to receive(:later) { |*, **, &block| callbacks << block }
    args = { batch_id: batch.id }
    sign_in(other)
    get "#{batch_url}.json"
    expect(response.parsed_body.fetch("batch")).to include(
      "phase" => "queued",
      "can_recover" => false
    )
    post "#{batch_url}/recover.json", params: args
    expect(response).to have_http_status(:forbidden)
    sign_in(owner)
    get "#{batch_url}.json"
    expect(response.parsed_body.fetch("batch")).to include(
      "phase" => "queued",
      "total" => 1235,
      "translated" => 0,
      "can_recover" => true
    )
    2.times { post "#{batch_url}/recover.json", params: args }
    expect(callbacks.size).to eq(1)
    duplicate = jobs.shift
    expect(ai).to receive(:generate).once do
      expect(batch.reload.payload(owner)).to include(phase: "translating", can_recover: false)
      Jobs::VslTranslateEntry.new.execute(duplicate)
      "译文"
    end
    callbacks.shift.call
    Jobs::VslTranslateEntry.new.execute(duplicate)
    expect(batch.reload.translated).to eq(1)
    expect(project.entries.find(duplicate[:entry_id]).revisions.count).to eq(1)
    expect(jobs.size).to eq(1)
  end

  it "discards a late result after an expired claim has been taken over" do
    sign_in(owner)
    entry
    SiteSetting.vslocalization_community_ai_bulk_enabled = true
    allow(ai).to receive(:community_enabled?).and_return(true)
    post "#{batch_url}.json"
    batch = DiscourseVsLocalization::AiBatch.find(response.parsed_body.dig("batch", "id"))
    job = jobs.shift
    calls = 0
    allow(ai).to receive(:generate) do
      calls += 1
      if calls == 1
        batch.update_column(:claim_until, 1.second.ago)
        Jobs::VslTranslateEntry.new.execute(job)
        "late"
      else
        "recovered"
      end
    end
    Jobs::VslTranslateEntry.new.execute(job)
    expect(batch.reload).to have_attributes(state: "completed", translated: 1)
    expect(entry.reload.target).to eq("recovered")
    expect(entry.revisions.where(action: "ai").count).to eq(1)
  end

  it "stops a failing provider after one request, shows the reason and retries untranslated keys" do
    sign_in(owner)
    entry
    editor.create!(key: "stone", source: "Stone", target: "")
    put "#{settings_url}.json", params: { preference: personal }
    allow(provider).to receive(:complete).and_raise(Net::ReadTimeout)
    post "#{batch_url}.json"
    Jobs::VslTranslateEntry.new.execute(jobs.shift)
    get "#{batch_url}.json"
    expect(response.parsed_body.fetch("batch")).to include(
      "state" => "stopped",
      "failed" => 1,
      "error" => I18n.t("vsl.ai_errors.timeout")
    )
    expect(jobs).to be_empty
    allow(provider).to receive(:complete).and_return("译文")
    post "#{batch_url}.json"
    expect(response.parsed_body.dig("batch", "total")).to eq(2)
    Jobs::VslTranslateEntry.new.execute(jobs.shift) until jobs.empty?
    get "#{batch_url}.json"
    expect(response.parsed_body.fetch("batch")).to include(
      "state" => "completed",
      "translated" => 2
    )
  end

  it "applies separate community defaults and overrides at the workspace, provider and batch endpoints" do
    sign_in(owner)
    allow(ai).to receive(:community_enabled?).and_return(true)
    url = "/l10n/#{project.id}/entries"
    get "#{url}.json"
    expect(response.parsed_body).to include("ai_enabled" => true, "ai_batch_enabled" => false)
    post "#{batch_url}.json"
    expect(response).to have_http_status(:service_unavailable)
    expect(jobs).to be_empty

    SiteSetting.vslocalization_community_ai_suggestions_enabled = false
    post "#{settings_url}/test.json", params: { preference: { mode: "community" } }
    expect(response).to have_http_status(:service_unavailable)
    SiteSetting.vslocalization_community_ai_bulk_enabled = true
    get "#{url}.json"
    expect(response.parsed_body).to include("ai_enabled" => false, "ai_batch_enabled" => true)
    post "#{url}/#{entry.id}/suggest.json", params: { source: "Lamp", target: "", usage: "batch" }
    expect(response).to have_http_status(:service_unavailable)
    expect(response.parsed_body["errors"]).to eq([I18n.t("vsl.ai_errors.community_suggestions_disabled")])
    post "#{batch_url}.json"
    expect(response).to have_http_status(:accepted)
    expect(ai).to receive(:generate).with(project, entry, "Lamp", "", owner, usage: :batch).and_return("灯")
    Jobs::VslTranslateEntry.new.execute(jobs.shift)
    expect(entry.reload.target).to eq("灯")

    SiteSetting.vslocalization_community_ai_bulk_enabled = false
    put "#{settings_url}.json", params: { preference: personal }
    get "#{url}.json"
    expect(response.parsed_body).to include("ai_enabled" => true, "ai_batch_enabled" => true)
    SiteSetting.vslocalization_ai_enabled = false
    get "#{url}.json"
    expect(response.parsed_body).to include("ai_enabled" => false, "ai_batch_enabled" => false)
  end

  it "keeps saved drafts, drops the in-flight reply and allows only the starter or an admin to stop" do
    sign_in(owner)
    put "#{settings_url}.json", params: { preference: personal }
    entry
    pending = editor.create!(key: "stone", source: "Stone", target: "")
    post "#{batch_url}.json"
    id = response.parsed_body.dig("batch", "id")
    stop_url = "#{batch_url}/stop.json"
    admin = Fabricate(:admin)
    worker = Jobs::VslTranslateEntry.new
    allow(provider).to receive(:complete).and_return("灯")
    worker.execute(jobs.shift)
    sign_in(other)
    get "#{batch_url}.json"
    expect(response.parsed_body.dig("batch", "can_stop")).to be(false)
    post stop_url, params: { batch_id: id }
    expect(response).to have_http_status(:forbidden)
    sign_in(owner)
    expect(provider).to receive(:complete).once do
      get "#{batch_url}.json"
      expect(response.parsed_body.fetch("batch")).to include("can_stop" => true, "phase" => "translating")
      2.times { post stop_url, params: { batch_id: id } }
      expect(response.parsed_body.fetch("batch")).to include(
        "state" => "cancelled", "can_stop" => false, "can_recover" => false, "translated" => 1, "failed" => 0
      )
      "late reply"
    end
    job = jobs.shift
    worker.execute(job)
    worker.execute(job)
    post "#{batch_url}/recover.json", params: { batch_id: id }
    expect(response.parsed_body.dig("batch", "state")).to eq("cancelled")
    expect(jobs).to be_empty
    expect(entry.reload.target).to eq("灯")
    expect(pending.reload).to have_attributes(target: "", ai_batch_id: nil)
    expect(pending.revisions.count).to eq(1)

    post "#{batch_url}.json"
    replacement = response.parsed_body.fetch("batch")
    expect(replacement).to include("total" => 1, "state" => "running")
    sign_in(admin)
    post stop_url, params: { batch_id: id }
    expect(response).to have_http_status(:not_found)
    get "#{batch_url}.json"
    expect(response.parsed_body.fetch("batch")).to include("id" => replacement["id"], "can_stop" => true)
    post stop_url, params: { batch_id: replacement["id"] }
    worker.execute(jobs.shift)
    expect(response.parsed_body.fetch("batch")).to include("state" => "cancelled", "translated" => 0)
  end
end
