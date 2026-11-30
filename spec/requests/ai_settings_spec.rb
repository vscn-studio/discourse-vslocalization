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
      creator: owner,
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
    batch = DiscourseVsLocalization::AiBatch.create!(project: project, user: owner, total: 1235)
    project.entries.update_all(ai_batch_id: batch.id)
    jobs << { batch_id: batch.id, entry_id: project.entries.minimum(:id) }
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
    limit = DiscourseVsLocalization::AiBatch::MAX_ENTRIES_PER_REQUEST
    expect(ai).to receive(:generate_batch).once do |_, entries, _|
      expect(entries.size).to eq(limit)
      expect(batch.reload.payload(owner)).to include(phase: "translating", can_recover: false)
      Jobs::VslTranslateEntry.new.execute(duplicate)
      entries.to_h { |item| [item.id, "译文"] }
    end
    callbacks.shift.call
    Jobs::VslTranslateEntry.new.execute(duplicate)
    expect(batch.reload.translated).to eq(limit)
    expect(project.entries.find(duplicate[:entry_id]).revisions.count).to eq(1)
    expect(jobs.size).to eq(1)
  end

  it "recovers one stalled part while another is translating and only retries its missing translations" do
    sign_in(owner)
    put "#{settings_url}.json", params: { preference: personal }
    SiteSetting.vslocalization_ai_bulk_concurrency = 2
    limit = DiscourseVsLocalization::AiBatch::MAX_ENTRIES_PER_REQUEST
    count = 3 * limit
    project.entries.insert_all!(count.times.map { |i| { key: "demo:k-#{i}", source: "Text #{i}" } })
    ids = project.entries.order(:id).ids
    project.update!(total_count: count)
    post "#{batch_url}.json"
    batch = DiscourseVsLocalization::AiBatch.find(response.parsed_body.dig("batch", "id"))
    expect(jobs.size).to eq(2)
    first, stalled = jobs.shift(2)
    worker = Jobs::VslTranslateEntry.new
    missing_id = ids[limit + 1]
    calls = []

    allow(ai).to receive(:generate_batch) do |_, group, _|
      requested = group.map(&:id)
      calls << requested
      targets = requested.to_h { |id| [id, "译文 #{id}"] }
      if requested.first == ids.first
        batch.parts.find(stalled[:part_id]).update_column(:updated_at, 2.minutes.ago)
        Jobs::VslResumeAiBatches.new.execute({})
        expect(jobs).to eq([stalled])
        worker.execute(jobs.shift)
        worker.execute(stalled)
        worker.execute(first)
        expect(batch.reload).to have_attributes(state: "running", translated: limit - 1)
        item = project.entries.find(ids.first)
        editor.change!(item.id, version: item.version, source: item.source, target: "人工译文")
      elsif requested.size > 1
        targets.delete(missing_id)
      end
      targets
    end
    worker.execute(first)
    worker.execute(jobs.shift) until jobs.empty?
    expect(calls).to eq([ids.first(limit), ids.slice(limit, limit), [missing_id], ids.last(limit)])
    expect(batch.reload).to have_attributes(state: "completed", translated: count - 1, skipped: 1, failed: 0)
    expect(project.reload).to have_attributes(translated_count: count, confirmed_count: 0)
    expect(project.entries.find(ids.first).target).to eq("人工译文")
    entry = project.entries.find(missing_id)
    expect(entry).to have_attributes(version: 2, confirmed: false, target: "译文 #{missing_id}")
    expect(entry.revisions.sole).to have_attributes(
      user_id: owner.id, version: 2, action: "ai", translation_origin: "batch",
      before: { "source" => entry.source, "target" => "", "confirmed" => false }, after: entry.snapshot
    )
    expect(DiscourseVsLocalization::Revision.where(action: "ai").count).to eq(count - 1)
  end

  it "discards other parts' in-flight replies when one hits the provider rate limit" do
    sign_in(owner)
    put "#{settings_url}.json", params: { preference: personal }
    long = "x" * DiscourseVsLocalization::AiBatch::MAX_TEXT_BYTES_PER_REQUEST
    entries = 3.times.map { |i| editor.create!(key: "book-#{i}", source: long, target: "") }
    SiteSetting.vslocalization_ai_bulk_concurrency = 2
    post "#{batch_url}.json"
    expect(jobs.size).to eq(2)
    worker = Jobs::VslTranslateEntry.new
    expect(ai).to receive(:generate_batch).twice do |_, group, _|
      if group.first.id == entries.first.id
        worker.execute(jobs.shift)
        { group.first.id => "Late translation" }
      else
        raise DiscourseVsLocalization::AiSuggestion::Unavailable, "rate_limit"
      end
    end
    worker.execute(jobs.shift)
    get "#{batch_url}.json"
    expect(response.parsed_body.fetch("batch")).to include(
      "state" => "stopped", "translated" => 0, "failed" => 1, "error" => I18n.t("vsl.ai_errors.rate_limit")
    )
    expect(project.reload.translated_count).to eq(0)
    expect(entries.map { |item| item.reload.target }).to all(eq(""))
    expect(DiscourseVsLocalization::Revision.where(action: "ai")).to be_empty
    expect(jobs).to be_empty
  end

  it "discards a late result after an expired claim has been taken over" do
    sign_in(owner)
    entry
    long = "x" * DiscourseVsLocalization::AiBatch::MAX_TEXT_BYTES_PER_REQUEST
    stone = editor.create!(key: "stone", source: long, target: "")
    SiteSetting.vslocalization_community_ai_bulk_enabled = true
    allow(ai).to receive(:community_enabled?).and_return(true)
    post "#{batch_url}.json"
    batch = DiscourseVsLocalization::AiBatch.find(response.parsed_body.dig("batch", "id"))
    job = jobs.shift
    calls = 0
    allow(ai).to receive(:generate_batch) do |_, entries, _|
      calls += 1
      target = calls == 1 ? "late" : "recovered"
      if calls == 1
        batch.parts.find(job.fetch(:part_id)).update_column(:claim_until, 1.second.ago)
        Jobs::VslTranslateEntry.new.execute(job)
      end
      entries.to_h { |item| [item.id, target] }
    end
    Jobs::VslTranslateEntry.new.execute(job)
    expect(batch.reload).to have_attributes(state: "running", translated: 1)
    Jobs::VslTranslateEntry.new.execute(jobs.shift)
    expect(batch.reload).to have_attributes(state: "completed", translated: 2)
    [entry, stone].each do |item|
      expect(item.reload.target).to eq("recovered")
      expect(item.revisions.where(action: "ai").count).to eq(1)
    end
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
    expect(provider).to have_received(:complete).once
    allow(provider).to receive(:complete).and_return("译文")
    post "#{batch_url}.json"
    expect(response.parsed_body.dig("batch", "total")).to eq(2)
    Jobs::VslTranslateEntry.new.execute(jobs.shift) until jobs.empty?
    get "#{batch_url}.json"
    expect(response.parsed_body.fetch("batch")).to include(
      "state" => "completed",
      "translated" => 2
    )
    # The plain-text provider needed one grouped attempt and two single-entry requests on restart.
    expect(provider).to have_received(:complete).exactly(4).times
  end

  it "bounds requests by entry count and UTF-8 size and saves out-of-order translations by ID" do
    sign_in(owner)
    SiteSetting.vslocalization_ai_bulk_concurrency = 1
    put "#{settings_url}.json", params: { preference: personal }
    allow(SiteSetting).to receive(:vslocalization_ai_glossary).and_return("Axe = 斧")
    batch_class = DiscourseVsLocalization::AiBatch
    count = batch_class::MAX_ENTRIES_PER_REQUEST
    half = "石" * (batch_class::MAX_TEXT_BYTES_PER_REQUEST / 6 + 1)
    sources = Array.new(count) { |i| "Tool #{i}" } + [half, half, "Handle", half * 2, "Tail"]
    keys = sources.each_with_index.map do |source, i|
      editor.create!(key: "tool-#{i}", source: source, target: "").key
    end
    requests = []
    allow(provider).to receive(:complete) do |preference, system, content|
      expect(preference.user_id).to eq(owner.id)
      expect(system).to include("en to zh-cn", "Axe = 斧", "Lamp = 灯", "Use game terms")
      data = JSON.parse(content)
      if (rows = data["entries"])
        expect(system).to include("JSON array")
        requests << rows.pluck("key")
        rows.reverse.map { |row| { id: row.fetch("id"), translation: "译 #{row.fetch("key")}" } }.to_json
      else
        requests << [data.fetch("key")]
        "译 #{data.fetch("key")}"
      end
    end
    post "#{batch_url}.json"
    expect(jobs.size).to eq(1)
    worker = Jobs::VslTranslateEntry.new
    worker.execute(jobs.shift) until jobs.empty?
    expect(requests).to eq([keys.take(count), [keys[count]], keys[count + 1, 2], [keys[-2]], [keys.last]])
    expect(project.reload.translated_count).to eq(keys.size)
    expect(project.entries.order(:id).pluck(:target)).to eq(keys.map { |key| "译 #{key}" })
    expect(DiscourseVsLocalization::Revision.where(user: owner, action: "ai", translation_origin: "batch").count).to eq(keys.size)
  end

  it "saves valid rows immediately and only retries unresolved IDs after queue recovery" do
    sign_in(owner)
    put "#{settings_url}.json", params: { preference: personal }
    entries = 5.times.map { |i| editor.create!(key: "key-#{i}", source: "Text #{i}", target: "") }
    first, duplicate, missing, invalid, last = entries
    singles = []
    allow(provider).to receive(:complete) do |_, _, content|
      input = JSON.parse(content)
      if input["entries"]
        [
          { id: last.id.to_s, translation: " 末\n行 " },
          { id: duplicate.id, translation: "含糊" },
          { id: last.id + 1, translation: "未知" },
          { id: invalid.id, translation: ["非法值"] },
          { id: first.id, translation: "首" },
          { id: duplicate.id, translation: "重复" }
        ].to_json
      else
        singles << input.fetch("key")
        input["key"] == missing.key ? " " : "重试 #{input.fetch("key")}"
      end
    end
    post "#{batch_url}.json"
    batch = DiscourseVsLocalization::AiBatch.find(response.parsed_body.dig("batch", "id"))
    worker = Jobs::VslTranslateEntry.new
    worker.execute(jobs.shift)
    expect(batch.reload).to have_attributes(state: "running", translated: 2, failed: 0)
    expect(batch.pending_entries.order(:id).pluck(:id)).to eq([duplicate.id, missing.id, invalid.id])
    expect(first.reload.target).to eq("首")
    expect(last.reload.target).to eq(" 末\n行 ")

    jobs.clear
    batch.update_column(:updated_at, 2.minutes.ago)
    Jobs::VslResumeAiBatches.new.execute({})
    worker.execute(jobs.shift) until jobs.empty?
    expect(singles).to eq([duplicate.key, missing.key, invalid.key])
    expect(batch.reload).to have_attributes(state: "completed", translated: 4, failed: 1, last_error: "response")
    expect(batch.pending_entries).to be_empty
    expect(missing.reload.target).to eq("")
    expect(missing.revisions.where(action: "ai")).to be_empty
    expect(duplicate.reload.target).to eq("重试 #{duplicate.key}")
    expect(invalid.reload.target).to eq("重试 #{invalid.key}")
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
    long_source = "x" * DiscourseVsLocalization::AiBatch::MAX_TEXT_BYTES_PER_REQUEST
    saved = editor.create!(key: "description", source: long_source, target: "")
    entry
    pending = editor.create!(key: "stone", source: "Stone", target: "")
    post "#{batch_url}.json"
    id = response.parsed_body.dig("batch", "id")
    stop_url = "#{batch_url}/stop.json"
    admin = Fabricate(:admin)
    worker = Jobs::VslTranslateEntry.new
    allow(provider).to receive(:complete).and_return("已保存")
    worker.execute(jobs.shift)
    sign_in(other)
    get "#{batch_url}.json"
    expect(response.parsed_body.dig("batch", "can_stop")).to be(false)
    post stop_url, params: { batch_id: id }
    expect(response).to have_http_status(:forbidden)
    sign_in(owner)
    expect(provider).to receive(:complete).once do |_, _, content|
      ids = JSON.parse(content).fetch("entries").pluck("id")
      expect(ids).to eq([entry.id, pending.id])
      get "#{batch_url}.json"
      expect(response.parsed_body.fetch("batch")).to include("can_stop" => true, "phase" => "translating")
      2.times { post stop_url, params: { batch_id: id } }
      expect(response.parsed_body.fetch("batch")).to include(
        "state" => "cancelled", "can_stop" => false, "can_recover" => false, "translated" => 1, "failed" => 0
      )
      ids.map { |entry_id| { id: entry_id, translation: "late reply" } }.to_json
    end
    job = jobs.shift
    worker.execute(job)
    worker.execute(job)
    post "#{batch_url}/recover.json", params: { batch_id: id }
    expect(response.parsed_body.dig("batch", "state")).to eq("cancelled")
    expect(jobs).to be_empty
    expect(saved.reload.target).to eq("已保存")
    [entry, pending].each do |item|
      expect(item.reload).to have_attributes(target: "", ai_batch_id: nil)
      expect(item.revisions.count).to eq(1)
    end

    post "#{batch_url}.json"
    replacement = response.parsed_body.fetch("batch")
    expect(replacement).to include("total" => 2, "state" => "running")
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
