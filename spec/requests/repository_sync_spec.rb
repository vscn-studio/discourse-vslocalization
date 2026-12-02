# frozen_string_literal: true

require "rails_helper"
require "active_support/testing/time_helpers"

RSpec.describe "Scheduled repository synchronization" do
  include ActiveSupport::Testing::TimeHelpers
  let(:repo) { instance_double(DiscourseVsLocalization::GithubRepository) }
  let(:sync) { DiscourseVsLocalization::RepositorySync.new(repo) }
  let(:links) { DiscourseVsLocalization::RepositoryBinding }
  let(:projects) { DiscourseVsLocalization::Project }
  let(:state) { { head: "main-1" } }
  let(:files) { {} }
  let(:blobs) { {} }
  let(:commits) { [] }
  let(:player) { Fabricate(:user) }
  let(:root) { "projects/assets/demo-mod/1.2/demo/lang" }
  let(:source) { "#{root}/en.json" }
  let(:target) { "#{root}/zh-cn.json" }
  let(:readme) { "projects/assets/demo-mod/1.2/demo/README.txt" }
  let(:credit) { "[#{player.username}](#{Discourse.base_url}/u/#{player.encoded_username(lower: true)})" }
  let(:game) { "projects/game/1.23.0-pre.2/assets/game/lang/zh-cn.json" }
  let(:project) { projects.find_by!(mod_id: "demo", version: "1.2") }
  let(:link) { links.find_by!(project: project) }
  let(:editor) { DiscourseVsLocalization::Editor.new(project, player) }
  let(:url) { "/l10n/#{project.id}/repository-sync" }

  def file(path, data)
    content = data.to_json
    sha = Digest::SHA256.hexdigest(content)
    blobs[sha] = content
    files[path] = sha
  end

  def edit(key, value, confirm: true)
    entry = project.entries.find_by!(key: "demo:#{key}")
    editor.change!(entry.id, version: entry.version, source: entry.source, target: value, confirm: confirm)
  end

  after { travel_back }

  before do
    travel_to Time.utc(2026, 12, 4, 7, 45)
    SiteSetting.vslocalization_enabled = SiteSetting.vslocalization_repository_sync_enabled = true
    SiteSetting.vslocalization_source_language = "en"
    SiteSetting.vslocalization_repository_push_hour_utc = 8
    allow(Jobs).to receive(:enqueue).with(:vsl_fetch_mod_metadata, any_args)
    allow(repo).to receive(:head) { state[:head] }
    allow(repo).to receive(:files) { |head| expect(head).to eq(state[:head]); files.dup }
    allow(repo).to receive(:text) { |sha| blobs.fetch(sha) if sha }
    allow(repo).to receive(:prepare_commit) do |head, changes, _date|
      state[:parent] = head
      state[:prepared] = changes.to_h do |change|
        sha = Digest::SHA256.hexdigest(change[:content])
        blobs[sha] = change[:content]
        change[:blob] = sha
        [change[:path], sha]
      end
      "bot-#{commits.size + 1}"
    end
    allow(repo).to receive(:advance!) do |sha|
      raise Octokit::Conflict if state[:parent] != state[:head]
      files.merge!(state.fetch(:prepared))
      commits << state[:prepared]
      state[:head] = sha
    end
  end

  it "discovers mod and game versions and commits only confirmed changes across projects once per day" do
    file(source, { lamp: "Lamp", box: "Box", draft: "Draft" })
    file(target, { lamp: "灯", "game:fire" => "火" })
    file(game, { "Contents:" => "容量" })
    file(root.sub("1.2", "1.1") + "/en.json", { old: "Old" })
    sync.run
    expect(projects.pluck(:mod_id, :version)).to contain_exactly(["demo", "1.1"], ["demo", "1.2"], ["game", "1.23.0-pre.2"])
    expect(projects.find_by!(mod_id: "demo", version: "1.1").entries.sole.source).to eq("Old")
    expect(project).to have_attributes(total_count: 4, confirmed_count: 2, translated_count: 2)
    expect(link).to have_attributes(directory: "demo-mod", version: "1.2", last_read_commit: "main-1")
    edit("box", "盒")
    edit("draft", "草稿", confirm: false)
    item = projects.find_by!(mod_id: "game").entries.sole
    DiscourseVsLocalization::Editor.new(item.project, player).change!(
      item.id, version: item.version, source: item.source, target: "内容：", confirm: true
    )
    sync.run
    expect(commits).to be_empty
    file(root.sub("1.2", "2.0") + "/en.json", { latest: "New" })
    state[:head] = "main-2"
    travel_to Time.utc(2026, 12, 4, 8, 2)
    sync.run
    game_readme = "projects/game/1.23.0-pre.2/assets/game/README.txt"
    expect(commits.sole.keys).to contain_exactly(target, readme, game, game_readme)
    expect(blobs.fetch(files.fetch(readme))).to eq("#{credit}\n")
    expect(blobs.fetch(files.fetch(game_readme))).to eq("#{credit}\n")
    expect(JSON.parse(blobs.fetch(files[target]))).to eq("lamp" => "灯", "game:fire" => "火", "box" => "盒")
    expect(JSON.parse(blobs.fetch(files[game]))).to eq("Contents:" => "内容：")
    expect(link.reload.version).to eq("1.2")
    expect { 2.times { sync.run } }.not_to change(DiscourseVsLocalization::Revision, :count)
    expect(commits.size).to eq(1)
  end

  it "backfills only credits for a published version and retains the target blob on retries" do
    file(source, { box: "Box", draft: "Draft" })
    sync.run
    edit("box", "盒", confirm: false)
    reviewer = Fabricate(:user)
    entry = project.entries.find_by!(key: "demo:box")
    DiscourseVsLocalization::Editor.new(project, reviewer).change!(
      entry.id, version: entry.version, source: entry.source, target: entry.target, confirm: true
    )
    draft = project.entries.find_by!(key: "demo:draft")
    DiscourseVsLocalization::Editor.new(project, Fabricate(:user)).change!(
      draft.id, version: draft.version, source: draft.source, target: "草稿"
    )
    file(target, { box: "盒" })
    state[:head] = "published-without-credits"
    language_sha = files.fetch(target)
    expect(sync.run(project_id: project.id)).to include(status: "pushed")
    expect(commits.sole.keys).to eq([readme])
    reviewer_credit = "[#{reviewer.username}](#{Discourse.base_url}/u/#{reviewer.encoded_username(lower: true)})"
    expect(blobs.fetch(files.fetch(readme)).lines(chomp: true)).to contain_exactly(credit, reviewer_credit)
    expect(link.reload.target_blob).to eq(language_sha)
    expect(sync.run(project_id: project.id)).to eq(status: "unchanged")

    nickname = "[Original nickname](#{Discourse.base_url}/u/#{reviewer.encoded_username(lower: true)})"
    blobs["legacy"] = "\uFEFFGuest、#{player.username}\r\n#{nickname}\r\n"
    files[readme] = "legacy"
    state[:head] = "external-credits"
    travel_to Time.utc(2026, 12, 4, 8)
    sync.run
    expect(commits.last.keys).to eq([readme])
    expect(blobs.fetch(files.fetch(readme))).to eq("\uFEFFGuest\r\n#{credit}\r\n#{nickname}\r\n")
    expect(link.reload.target_blob).to eq(language_sha)
    travel 1.day
    expect { sync.run }.not_to change { commits.size }
  end

  it "leaves credits blank for a past bot push when the only remaining revisions came from the repository" do
    file(target, { box: "盒" })
    sync.run
    link.update!(last_push_commit: "previous-bot-commit")
    expect(sync.run(project_id: project.id)).to include(status: "pushed")
    expect(commits.sole.keys).to eq([readme])
    expect(blobs.fetch(files.fetch(readme))).to eq("")
    expect(sync.run(project_id: project.id)).to eq(status: "unchanged")
  end

  it "tracks merged edits, preserves drafts and lets editors resolve conflicts against a versioned snapshot" do
    file(source, { lamp: "Lamp", box: "Box", axe: "Axe" })
    file(target, { lamp: "Old lamp", box: "Old box", axe: "Old axe" })
    sync.run
    edit("lamp", "Local lamp")
    edit("box", "Local draft", confirm: false)
    file(target, { lamp: "Remote lamp", box: "Remote box", axe: "Remote axe" })
    state[:head] = "external-pr-merged"
    travel_to Time.utc(2026, 12, 4, 8)
    sync.run
    expect(commits).to be_empty
    expect(project.entries.find_by!(key: "demo:axe").revisions.order(:version).last).to have_attributes(
      user_id: Discourse::SYSTEM_USER_ID, action: "repository_sync"
    )
    sign_in(player)
    get "#{url}.json"
    rows = response.parsed_body.fetch("items").index_by { |row| row.fetch("key") }
    lamp = rows.fetch("demo:lamp")
    expect(lamp).to include("base" => "Old lamp", "local" => "Local lamp", "remote" => "Remote lamp")
    edit("lamp", "Revised locally")
    post "#{url}/resolve.json", params: lamp.merge(choice: "local")
    expect(response).to have_http_status(:conflict)
    get "#{url}.json"
    rows = response.parsed_body.fetch("items").index_by { |row| row.fetch("key") }
    post "#{url}/resolve.json", params: rows.fetch("demo:lamp").merge(choice: "local")
    expect(response).to have_http_status(:no_content)
    post "#{url}/resolve.json", params: rows.fetch("demo:box").merge(choice: "remote")
    expect(response).to have_http_status(:no_content)
    expect(project.entries.find_by!(key: "demo:box")).to have_attributes(target: "Remote box", confirmed: true)
    expect(link.reload.conflicts).to be_empty
    travel_to Time.utc(2026, 12, 5, 8)
    sync.run
    expect(commits.size).to eq(1)
    expect(JSON.parse(blobs.fetch(files[target])).values).to contain_exactly("Revised locally", "Remote box", "Remote axe")
  end

  it "archives upstream removals and restores reappearing keys with history and accurate counters" do
    file(target, { only: "First" })
    sync.run
    item = project.entries.sole
    files.delete(target)
    state[:head] = "removed-version"
    travel_to Time.utc(2026, 12, 4, 8)
    sync.run
    expect(item.reload).to have_attributes(included: false, repository_archived: true, target: "First")
    expect(project.reload).to have_attributes(total_count: 0, translated_count: 0, confirmed_count: 0)
    expect(link.reload).to be_missing
    expect(commits).to be_empty
    file(target, { only: "Returned" })
    state[:head] = "restored-version"
    sync.run
    expect(item.reload).to have_attributes(included: true, repository_archived: false, target: "Returned", version: 3)
    expect(project.reload).to have_attributes(total_count: 1, translated_count: 1, confirmed_count: 1)
    expect(item.revisions.count).to eq(3)
  end

  it "imports literal multiline strings from historical releases and rejects other raw control bytes" do
    text = "{\"tooltip\":\"Roof\r\nFrame\tA\"}"
    blobs["old-release"] = text
    files[source] = "old-release"
    sync.run
    expect(project.entries.sole.source).to eq("Roof\r\nFrame\tA")
    expect { DiscourseVsLocalization::LanguageFile.parse(text.sub("Frame", "\x01")) }.to raise_error(JSON::ParserError)
  end

  it "waits until tomorrow to publish a workspace first bound after the daily run" do
    travel_to Time.utc(2026, 12, 4, 8)
    sync.run
    projects.create!(mod_id: "demo", version: "1.2", source_language: "en", target_language: "zh-cn")
    links.create!(project: project, directory: "demo-mod", version: "1.2")
    file(source, { box: "Box" })
    state[:head] = "midday-main"
    sync.run
    edit("box", "盒子")
    sync.run
    expect(commits).to be_empty
    travel 1.day
    sync.run
    expect(JSON.parse(blobs.fetch(files[target]))).to eq("box" => "盒子")
  end

  it "preserves both spellings when a repository dictionary contains a key and its qualified alias" do
    file(target, { "lamp" => "早期译名", "demo:lamp" => "现用译名" })
    travel_to Time.utc(2026, 12, 4, 8)
    sync.run
    expect(project.entries.sole.target).to eq("现用译名")
    expect(commits).to be_empty
    edit("lamp", "校对译名")
    travel 1.day
    sync.run
    expect(JSON.parse(blobs.fetch(files[target]))).to eq("lamp" => "早期译名", "demo:lamp" => "校对译名")
  end

  it "keeps excluded user additions untouched until a manager includes them and a contributor reviews the conflict" do
    file(source, { box: "Box" })
    sync.run
    item = editor.create!(key: "extra", source: "Extra", target: "待审核")
    file(target, { extra: "仓库新增" })
    state[:head] = "external-addition"
    travel_to Time.utc(2026, 12, 4, 8)
    sync.run
    expect(item.reload).to have_attributes(included: false, target: "待审核")
    expect(links.conflicted_entries(project)).to be_empty
    expect(commits).to be_empty
    DiscourseVsLocalization::Editor.new(project, Fabricate(:admin)).set_included!(item.id, version: item.version, included: true)
    expect(links.conflicted_entries(project).sole).to eq(item)
    sign_in(player)
    get "#{url}.json"
    conflict = response.parsed_body.fetch("items").sole
    expect(conflict).to include("local" => "待审核", "remote" => "仓库新增")
    post "#{url}/resolve.json", params: conflict.merge(choice: "remote")
    expect(item.reload).to have_attributes(target: "仓库新增", confirmed: true)
  end

  it "waits for the full base-game dictionary before creating a new snapshot" do
    file(game.sub("zh-cn", "en"), { box: "Box", lamp: "Lamp" })
    sync.run
    base = projects.find_by!(mod_id: "game")
    translator = DiscourseVsLocalization::Editor.new(base, player)
    box, lamp = base.entries.order(:key)
    translator.change!(box.id, version: 1, source: box.source, target: "箱", confirm: true)
    travel_to Time.utc(2026, 12, 4, 8)
    sync.run
    expect(links.find_by!(project: base).last_error).to eq("game_snapshot")
    expect(commits).to be_empty
    translator.change!(lamp.id, version: 1, source: lamp.source, target: "灯", confirm: true)
    travel 1.day
    sync.run
    expect(JSON.parse(blobs.fetch(files[game]))).to eq("box" => "箱", "lamp" => "灯")
  end

  it "rolls back a malformed project file and continues syncing other projects" do
    file(target, { box: "旧译文" })
    sync.run
    edit("box", "站内改动")
    file(target, { "box" => "远端改动", "x" * 520 => "Invalid key" })
    file(game, { "game:key" => "本体译文" })
    state[:head] = "malformed-mod"
    travel_to Time.utc(2026, 12, 4, 8)
    sync.run
    expect(link.reload).to have_attributes(last_read_commit: "main-1", last_error: "file", conflicts: {})
    expect(project.entries.sole).to have_attributes(target: "站内改动")
    expect(projects.find_by!(mod_id: "game").entries.sole.target).to eq("本体译文")
    expect(commits).to be_empty
    file(target, { box: "远端改动" })
    state[:head] = "fixed-file"
    sync.run
    expect(link.reload).to have_attributes(last_read_commit: "fixed-file", last_error: nil)
    expect(link.conflicts.keys).to eq(["demo:box"])
  end

  it "recognizes a push accepted before a timeout even after a later PR and a new local edit" do
    file(source, { box: "Box" })
    sync.run
    edit("box", "初稿已审")
    travel_to Time.utc(2026, 12, 4, 8)
    expect(repo).to receive(:advance!).once.ordered do |sha|
      files.merge!(state.fetch(:prepared))
      commits << sha
      raise Faraday::TimeoutError
    end
    sync.run
    edit("box", "再修改")
    file(target, { box: "初稿已审", external: "来自 PR" })
    state[:head] = "merged-after-bot"
    expect(repo).to receive(:ancestor?).with(commits.sole, state[:head]).and_return(true)
    sync.run
    expect(link.reload).to have_attributes(conflicts: {}, last_push_commit: commits.sole)
    expect(project.entries.order(:key).pluck(:target)).to eq(["再修改", "来自 PR"])
    expect(JSON.parse(blobs.fetch(files[target])).fetch("box")).to eq("初稿已审")
    travel 1.day
    expect(repo).to receive(:advance!).once.ordered do |sha|
      expect(state.fetch(:parent)).to eq("merged-after-bot")
      files.merge!(state.fetch(:prepared))
      state[:head] = sha
    end
    sync.run
    expect(JSON.parse(blobs.fetch(files[target]))).to eq("box" => "再修改", "external" => "来自 PR")
  end

  it "rechecks the local edit version before advancing main" do
    file(source, { box: "Box" })
    sync.run
    edit("box", "已确认")
    travel_to Time.utc(2026, 12, 4, 8)
    allow(repo).to receive(:prepare_commit) do |_parent, changes, _date|
      changes.each { |change| change[:blob] = "superseded-blob" }
      travel 1.second
      edit("box", "改为草稿", confirm: false)
      "superseded-commit"
    end
    expect(repo).not_to receive(:advance!)
    sync.run
    expect(files).not_to have_key(target)
    sync.run
    expect(project.entries.sole).to have_attributes(target: "改为草稿", confirmed: false)
  end

  it "reconciles a main advance before retrying publication and preserves the other commit" do
    file(source, { lamp: "Lamp" })
    sync.run
    edit("lamp", "Ready")
    travel_to Time.utc(2026, 12, 4, 8)
    expect(repo).to receive(:advance!).once.ordered do
      file(target, { external: "Other PR" })
      state[:head] = "new-main"
      raise Octokit::Conflict
    end
    sync.run
    expect(link.reload.last_push_commit).to be_nil
    error_key = DiscourseVsLocalization::RepositorySync::ERROR
    expect(PluginStore.get(DiscourseVsLocalization::PLUGIN_NAME, error_key)).to eq("ref")
    expect(repo).to receive(:advance!).once.ordered do |sha|
      expect(state.fetch(:parent)).to eq("new-main")
      files.merge!(state.fetch(:prepared))
      state[:head] = sha
    end
    expect(repo).to receive(:ancestor?).with("bot-1", "new-main").and_return(false)
    sync.run
    expect(JSON.parse(blobs.fetch(files[target]))).to eq("external" => "Other PR", "lamp" => "Ready")
    expect(PluginStore.get(DiscourseVsLocalization::PLUGIN_NAME, error_key)).to be_nil
  end

  it "requires a site administrator to bind existing workspaces and never rebinds them on discovery" do
    legacy = projects.create!(mod_id: "demo", source_language: "en", target_language: "zh-cn")
    url = "/l10n/#{legacy.id}/repository-sync"
    file(target, { key: "Old" })
    sync.run
    expect(links.count).to eq(0)
    sign_in(player)
    put "#{url}.json", params: { directory: "demo-mod", version: "1.2" }
    expect(response).to have_http_status(:forbidden)
    sign_in(Fabricate(:admin))
    put "#{url}.json", params: { directory: "../unsafe", version: "1.2" }
    expect(response).to have_http_status(:unprocessable_entity)
    put "#{url}.json", params: { directory: "demo-mod", version: "1.2" }
    expect(response).to have_http_status(:no_content)
    sync.run
    expect(project.entries.sole.target).to eq("Old")
    put "#{url}.json", params: { directory: "demo-mod", version: "2.0" }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(link.version).to eq("1.2")
    delete "#{url}.json"
    expect(response).to have_http_status(:no_content)
    state[:head] = "later"
    sync.run
    expect(links.count).to eq(0)
  end

  it "allows only admins to push the selected version without consuming the scheduled export" do
    other_source = source.sub("1.2", "2.0")
    other_target = target.sub("1.2", "2.0")
    file(source, { box: "Old box" })
    file(other_source, { box: "New box" })
    sync.run
    other = projects.find_by!(mod_id: "demo", version: "2.0")
    other_entry = other.entries.sole
    DiscourseVsLocalization::Editor.new(other, player).change!(
      other_entry.id, version: 1, source: other_entry.source, target: "新版", confirm: true
    )
    edit("box", "旧版")
    allow(DiscourseVsLocalization::RepositorySync).to receive(:new).and_return(sync)
    sign_in(player)
    post "#{url}/push.json"
    expect(response).to have_http_status(:forbidden)
    sign_in(Fabricate(:admin))
    post "#{url}/push.json", params: { version: "2.0" }
    expect(response.parsed_body).to include("status" => "pushed", "commit" => "bot-1")
    expect(commits.sole.keys).to contain_exactly(target, readme)
    expect(JSON.parse(blobs.fetch(files.fetch(target)))).to eq("box" => "旧版")
    post "#{url}/push.json"
    expect(response.parsed_body).to include("status" => "unchanged")
    travel_to Time.utc(2026, 12, 4, 8)
    sync.run
    expect(commits.last.keys).to contain_exactly(other_target, readme.sub("1.2", "2.0"))
    expect(JSON.parse(blobs.fetch(files.fetch(other_target)))).to eq("box" => "新版")
  end

  it "shows the last failing Git resource, handles legacy 404s and clears the error after a successful poll" do
    file(source, { box: "Box" })
    sync.run
    sign_in(player)
    store = DiscourseVsLocalization::PLUGIN_NAME
    error_key = DiscourseVsLocalization::RepositorySync::ERROR
    PluginStore.set(store, error_key, "installation")
    get "#{url}.json"
    expect(response.parsed_body.fetch("error")).to eq(I18n.t("vsl.repository_errors.installation"))

    state[:head] = "next-main"
    resource = "git/trees/missing-sha"
    expect(repo).to receive(:files).once.and_raise(DiscourseVsLocalization::GithubRepository::MissingResource.new("git_read", resource))
    sync.run
    get "#{url}.json"
    expect(response.parsed_body.fetch("error")).to eq(I18n.t("vsl.repository_errors.git_read", resource: resource))

    expect(repo).to receive(:files).once.and_return(files.dup)
    sync.run
    get "#{url}.json"
    expect(response.parsed_body).not_to have_key("error")
  end
end
