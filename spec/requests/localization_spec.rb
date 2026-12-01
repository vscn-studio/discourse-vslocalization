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
    allow(Jobs).to receive(:enqueue).with(:vsl_fetch_mod_metadata, any_args)
  end

  it "creates independent workspaces by normalized mod ID and explicitly confirmed version" do
    sign_in(user)
    post "/l10n/projects.json", params: { mod_id: "carryon" }
    expect(response).to have_http_status(:bad_request)
    expect { post "/l10n/projects.json", params: { mod_id: " CarryOn ", version: "1.2" } }.to change(
      projects,
      :count
    ).by(1).and not_change(Topic, :count).and not_change(Category, :count)
    expect(response).to have_http_status(:created)
    id = response.parsed_body.dig("project", "id")
    SiteSetting.vslocalization_target_language = "fr"
    post "/l10n/projects.json", params: { mod_id: "carryon", version: "1.2" }
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body["project_id"]).to eq(id)
    expect(projects.find(id).target_language).to eq("zh-cn")
    post "/l10n/projects.json", params: { mod_id: "carryon", version: "2.0-pre.1" }
    expect(response).to have_http_status(:created)
    second = response.parsed_body.fetch("project").fetch("id")
    post "/l10n/#{second}/entries.json", params: { key: "only", source: "New", target: "" }
    get "/l10n/#{id}/entries.json"
    expect(response.parsed_body.fetch("items")).to be_empty
    expect(response.parsed_body.fetch("versions").pluck("version")).to contain_exactly("1.2", "2.0-pre.1")
    get "/l10n/catalog.json", params: { q: "carryon" }
    expect(response.parsed_body.fetch("items").sole.fetch("id")).to eq(second)
    post "/l10n/projects.json", params: { mod_id: "carryon@1.2.3", version: "1.2" }
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it "looks up releases for an exact mod ID and lists known game versions without querying ModDB" do
    sign_in(user)
    allow(DiscourseVsLocalization::ModMetadata).to receive(:from_library).with("demo").and_return("versions" => %w[1.2 1.0])
    expect(FileHelper).not_to receive(:download)
    get "/l10n/versions.json", params: { mod_id: " Demo " }
    expect(response.parsed_body.fetch("versions")).to eq(%w[1.2 1.0])
    projects.create!(mod_id: "game", version: "1.23.0-pre.2", source_language: "en", target_language: "zh-cn")
    get "/l10n/versions.json", params: { mod_id: "game" }
    expect(response.parsed_body.fetch("versions")).to eq(["1.23.0-pre.2"])
  end

  it "keeps history, progress, conflicts, restoration and contributor searches consistent" do
    sign_in(user)
    post "/l10n/projects.json", params: { mod_id: "carryon", version: "1.2" }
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
      "avatar_template" => user.avatar_template,
      "edits" => 4,
      "mods" => 1
    )
    get "#{path}.json", params: { state: "untranslated" }
    expect(response.parsed_body["items"]).to be_empty
    post "#{path}.json", params: { key: "carryon:help", source: "Another", target: "" }
    expect(response.status).to eq(400)
  end

  it "lets the creator identify an unbound legacy workspace once and preserves its entries" do
    old = projects.create!(mod_id: "demo", creator: user, source_language: "en", target_language: "zh-cn")
    entry = DiscourseVsLocalization::Editor.new(old, user).create!(key: "key", source: "Source", target: "译文")
    path = "/l10n/#{old.id}/version.json"
    sign_in(Fabricate(:user))
    put path, params: { version: "1.0" }
    expect(response).to have_http_status(:forbidden)
    sign_in(user)
    put path, params: { version: "1.0" }
    expect(response).to have_http_status(:ok)
    put path, params: { version: "2.0" }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(old.reload.version).to eq("1.0")
    expect(old.entries.sole).to eq(entry)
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
      [:post, "/l10n/#{project.id}/ai-batch"],
      [:post, "/l10n/#{project.id}/ai-batch/stop"],
      [:post, "/l10n/#{project.id}/import"],
      [:delete, "/l10n/#{project.id}"]
    ].each do |method, url|
      public_send(method, "#{url}.json")
      expect(response.status).to eq(403)
    end
  end

  it "runs one project-wide AI batch, protects concurrent edits and can retry failed keys" do
    sign_in(user)
    project = projects.create!(mod_id: "example", creator: user, source_language: "en", target_language: "zh-cn")
    editor = DiscourseVsLocalization::Editor.new(project, user)
    entries = 27.times.map { |i| editor.create!(key: "key-#{i}", source: "Text #{i}", target: "") }
    kept = editor.create!(key: "existing", source: "Keep", target: "已有草稿")
    confirmed = editor.create!(key: "done", source: "Done", target: "已完成")
    editor.change!(confirmed.id, version: 1, source: "Done", target: "已完成", confirm: true)
    url = "/l10n/#{project.id}/ai-batch"
    ai = DiscourseVsLocalization::AiSuggestion
    allow(ai).to receive(:community_enabled?).and_return(true)
    SiteSetting.vslocalization_ai_enabled = true
    SiteSetting.vslocalization_community_ai_bulk_enabled = false
    post "#{url}.json"
    expect(response).to have_http_status(:service_unavailable)
    SiteSetting.vslocalization_community_ai_bulk_enabled = true
    queue = []
    allow(Jobs).to receive(:enqueue).with(:vsl_translate_entry, any_args) { |_, args|
      queue << args
    }
    post "#{url}.json"
    expect(response).to have_http_status(:accepted)
    batch = response.parsed_body.fetch("batch")
    expect(batch).to include("total" => 27, "state" => "running")
    post "#{url}.json"
    expect(response.parsed_body.fetch("batch")).to eq(batch)
    expect(queue.length).to eq(2)
    queue.clear
    DiscourseVsLocalization::AiBatch.find(batch["id"]).parts.update_all(updated_at: 20.minutes.ago)
    Jobs::VslResumeAiBatches.new.execute({})
    expect(queue.length).to eq(2)
    allow(ai).to receive(:generate_batch) do |_project, group, _user|
      group.each_with_object({}) do |entry, result|
        if entry.id == entries.first.id
          editor.change!(entry.id, version: entry.version, source: entry.source, target: "人工译文")
        end
        result[entry.id] = "译文 #{entry.id}" unless entry.id == entries.last.id
      end
    end
    worker = Jobs::VslTranslateEntry.new
    first = queue.shift
    worker.execute(first)
    worker.execute(first)
    get "#{url}.json"
    expect(response.parsed_body.fetch("batch")).to include(
      "skipped" => 1, "translated" => DiscourseVsLocalization::AiBatch::MAX_ENTRIES_PER_REQUEST - 1
    )
    worker.execute(queue.shift) until queue.empty?
    get "/l10n/#{project.id}/entries.json"
    expect(response.parsed_body.fetch("ai_batch")).to include(
      "state" => "completed",
      "translated" => 25,
      "skipped" => 1,
      "failed" => 1
    )
    expect(entries.first.reload.target).to eq("人工译文")
    expect(entries[1].reload.confirmed).to be(false)
    expect(entries[1].revisions.order(:version).last).to have_attributes(
      action: "ai",
      user_id: user.id
    )
    expect(kept.reload.target).to eq("已有草稿")
    expect(confirmed.reload.confirmed).to be(true)
    post "#{url}.json"
    expect(response.parsed_body.dig("batch", "total")).to eq(1)
    allow(ai).to receive(:generate_batch).and_return({ entries.last.id => "重试成功" })
    worker.execute(queue.shift)
    expect(entries.last.reload.target).to eq("重试成功")
    expect(project.reload.translated_count).to eq(29)
    post "#{url}.json"
    expect(response.parsed_body.fetch("batch")).to include("total" => 0, "state" => "completed")
    expect(queue).to be_empty
  end

  def upload(name, bytes, type = "application/json")
    Rack::Test::UploadedFile.new(StringIO.new(bytes), type, true, original_filename: name)
  end

  it "imports original base-game labels, duplicate keys and trailing commas through the create form" do
    sign_in(user)
    expect(DiscourseVsLocalization::ModMetadata).not_to receive(:from_library)
    expect(Jobs).not_to receive(:enqueue).with(:vsl_fetch_mod_metadata, any_args)
    data = <<~'JSON'
      {
        "item-blade-short-ruined": "Earlier",
        "When eaten: {0} sat\n": "When eaten: {0} sat\n",
        "Contents:": "Contents:",
        "item-blade-short-ruined": "Later",
        "empty": "",
      }
    JSON
    post "/l10n/projects.json", params: { mod_id: "Game", version: "1.23.0-pre.2", file: upload("en.json", data) }
    expect(response).to have_http_status(:created)
    expect(response.parsed_body.fetch("project")).to include(
      "name" => I18n.t("vsl.base_game"), "total" => 3, "translated" => 0
    )
    game = projects.find_by!(mod_id: "game")
    expect(game.entries.pluck(:key, :source).to_h).to eq(
      "game:item-blade-short-ruined" => "Later", "Contents:" => "Contents:",
      "When eaten: {0} sat\n" => "When eaten: {0} sat\n"
    )
    post "/l10n/#{game.id}/import.json", params: { file: upload("en.json", data) }
    expect(response.parsed_body.fetch("result")).to eq("added" => 0, "updated" => 0, "skipped" => 3)
    %w[[] {broken}].each do |invalid|
      post "/l10n/#{game.id}/import.json", params: { file: upload("en.json", invalid) }
      expect(response).to have_http_status(:unprocessable_entity)
    end
    post "/l10n/#{game.id}/import.json", params: { file: upload("en.json", "{\"bad\":\"\xff\"}".b) }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(game.entries.count).to eq(3)
  end

  it "stops an in-flight batch if AI is disabled before a suggestion is saved" do
    sign_in(user)
    project = projects.create!(mod_id: "example", creator: user, source_language: "en", target_language: "zh-cn")
    entry =
      DiscourseVsLocalization::Editor.new(project, user).create!(
        key: "lamp",
        source: "Lamp",
        target: ""
      )
    ai = DiscourseVsLocalization::AiSuggestion
    SiteSetting.vslocalization_ai_enabled = true
    SiteSetting.vslocalization_community_ai_bulk_enabled = true
    allow(ai).to receive(:community_enabled?).and_return(true)
    allow(Jobs).to receive(:enqueue).with(:vsl_translate_entry, any_args)
    post "/l10n/#{project.id}/ai-batch.json"
    batch_id = response.parsed_body.dig("batch", "id")
    allow(ai).to receive(:generate) do
      SiteSetting.vslocalization_community_ai_bulk_enabled = false
      "灯"
    end
    Jobs::VslTranslateEntry.new.execute(batch_id: batch_id, entry_id: entry.id)
    get "/l10n/#{project.id}/ai-batch.json"
    expect(response.parsed_body.fetch("batch")).to include(
      "state" => "stopped", "translated" => 0, "error" => I18n.t("vsl.ai_errors.community_bulk_disabled")
    )
    expect(entry.reload.target).to be_empty
    expect(entry.revisions.count).to eq(1)
    expect { project.destroy! }.to change(DiscourseVsLocalization::AiBatch, :count).by(-1)
    expect {
      Jobs::VslTranslateEntry.new.execute(batch_id: batch_id, entry_id: entry.id)
    }.not_to raise_error
  end

  it "imports multipart files on creation and later, including projects left pending by older versions" do
    sign_in(user)
    post "/l10n/projects.json",
         params: {
           mod_id: "demo",
           version: "1.2",
           file: upload("en.json", '{"lamp":"Lamp"}')
         }
    expect(response).to have_http_status(:created)
    project = projects.find(response.parsed_body.dig("project", "id"))
    expect(project.total_count).to eq(1)
    project.update_column(:import_state, "pending")
    zip =
      Zip::OutputStream.write_buffer do |archive|
        archive.put_next_entry("lang/zh_CN.json")
        archive.write({ lamp: "灯", stone: "石头" }.to_json)
      end
    2.times do |attempt|
      post "/l10n/#{project.id}/import.json",
           params: {
             file: upload("demo.zip", zip.string, "application/zip")
           }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["result"]).to eq(
        (
          if attempt.zero?
            { "added" => 1, "updated" => 1, "skipped" => 0 }
          else
            { "added" => 0, "updated" => 0, "skipped" => 2 }
          end
        )
      )
    end
    expect(project.reload.summary).to include(
      total: 2,
      translated: 2,
      confirmed: 0,
      import_state: "ready"
    )
    lamp = project.entries.find_by!(key: "demo:lamp")
    expect(lamp.revisions.order(:version).pluck(:user_id, :action)).to eq(
      [[user.id, "import"], [user.id, "import"]]
    )
    post "/l10n/#{project.id}/import.json", params: { file: upload("fr.json", '{"lamp":"Lampe"}') }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(project.reload.total_count).to eq(2)
  end

  it "rolls back project creation on a malformed upload and permits a corrected retry" do
    sign_in(user)
    post "/l10n/projects.json",
         params: {
           mod_id: "badzip",
           version: "1.2",
           file: upload("bad.zip", "invalid", "application/zip")
         }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(projects.where(mod_id: "badzip")).not_to exist
    post "/l10n/projects.json", params: { mod_id: "badzip", version: "1.2" }
    expect(response).to have_http_status(:created)
    expect(response.parsed_body.dig("project", "import_state")).to eq("awaiting_upload")
  end

  it "restricts whole-project deletion to admins and configured groups, cascades history and releases the mod ID" do
    sign_in(user)
    post "/l10n/projects.json",
         params: {
           mod_id: "demo",
           version: "1.2",
           file: upload("en.json", '{"lamp":"Lamp"}')
         }
    id = response.parsed_body.dig("project", "id")
    path = "/l10n/#{id}"
    entry = projects.find(id).entries.sole
    get "#{path}/entries.json"
    expect(response.parsed_body["can_delete"]).to be(false)
    delete "#{path}.json"
    expect(response).to have_http_status(:forbidden)
    expect(entry.revisions.count).to eq(1)
    group = Fabricate(:group)
    group.add(user)
    SiteSetting.vslocalization_project_manager_groups = "1|#{group.id}"
    get "#{path}/entries.json"
    expect(response.parsed_body["can_delete"]).to be(true)
    delete "#{path}.json"
    expect(response).to have_http_status(:no_content)
    expect(DiscourseVsLocalization::Entry.where(id: entry.id)).not_to exist
    expect(DiscourseVsLocalization::Revision.where(entry_id: entry.id)).not_to exist
    post "/l10n/projects.json", params: { mod_id: "demo", version: "1.2" }
    expect(response).to have_http_status(:created)
    new_id = response.parsed_body.dig("project", "id")
    sign_in(Fabricate(:admin))
    delete "/l10n/#{new_id}.json"
    expect(response).to have_http_status(:no_content)
  end
end
