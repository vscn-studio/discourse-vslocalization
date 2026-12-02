# frozen_string_literal: true

require "rails_helper"
require "webmock/rspec"

RSpec.describe "Localization pull request publishing" do
  let(:owner) { Fabricate(:user) }
  let(:project_version) { "1.2" }
  let(:project) do
    DiscourseVsLocalization::Project.create!(
      mod_id: "demo", version: project_version, creator: owner, source_language: "en", target_language: "zh-cn",
      metadata: { name: "Demo", release: "1.2", author: "Modder", logo: nil, official_url: "https://example.org" }
    )
  end
  let(:url) { "/l10n/#{project.id}/github-pr" }
  let(:upstream) { "vscn-studio/VintageStory-Chinese-Language-Package" }
  let(:fork) { "Player/renamed-fork" }
  let(:new_credit) { "[New](https://vintagestory.top/u/new)" }
  let(:params_for_pr) { { owner: "Player", repository: "renamed-fork", directory: "demo-mod", version: "1.2", authors: "Old\n#{new_credit}" } }
  let(:base) { "a" * 40 }
  let(:tree) { "b" * 40 }
  let(:commit) { "c" * 40 }
  let(:key) { OpenSSL::PKey::RSA.generate(2048) }
  let(:account) do
    UserAssociatedAccount.create!(
      user: owner, provider_name: "github", provider_uid: "42", last_used: Time.current,
      info: { nickname: "Player" }, credentials: { token: "read-fixture" }, extra: {}
    )
  end
  let(:install) { { id: 7, account: { id: 42 }, permissions: { contents: "write" } } }
  let(:repo) { { full_name: fork, owner: { id: 42, type: "User" }, fork: true, source: { full_name: upstream } } }
  let(:files) { {} }
  let(:writes) { {} }
  let(:editor) { DiscourseVsLocalization::Editor.new(project, owner) }

  before do
    SiteSetting.vslocalization_enabled = true
    allow(SiteSetting).to receive_messages(
      enable_github_logins: true, github_client_id: "login-app", github_client_secret: "public-reader",
      vslocalization_github_app_slug: "vsl-test",
      vslocalization_github_app_id: "11", vslocalization_github_private_key: key.to_pem
    )
    allow(Jobs).to receive(:enqueue).with(:vsl_fetch_mod_metadata, any_args)
  end

  def json_response(body, status = 200)
    { status: status, headers: { "Content-Type" => "application/json" }, body: body.to_json }
  end

  def api(path)
    "https://api.github.com/#{path}"
  end

  def stub_connection
    stub_request(:get, api("repos/#{fork}/installation")).to_return do |req|
      jwt = req.headers.fetch("Authorization").split.last
      claims, = JWT.decode(jwt, key.public_key, true, algorithm: "RS256")
      expect(claims.fetch("iss")).to eq("11")
      json_response(install)
    end
    stub_request(:post, api("app/installations/7/access_tokens")).with(
      body: { repositories: ["renamed-fork"], permissions: { contents: "write" } }
    ).to_return(json_response({ token: "fork-fixture" }, 201))
    stub_request(:get, api("repos/#{fork}")).with(headers: { "Authorization" => "token fork-fixture" }).to_return(json_response(repo))
  end

  def stub_upstream
    stub_request(:get, api("repos/#{upstream}/git/ref/heads/main")).with(
      basic_auth: ["login-app", "public-reader"]
    ).to_return(json_response({ object: { sha: base } }))
    stub_request(:get, api("repos/#{upstream}/git/commits/#{base}")).to_return(json_response({ tree: { sha: tree } }))
    prefix = api("repos/#{upstream}/contents/")
    stub_request(:get, %r{\A#{Regexp.escape(prefix)}}).with(query: { ref: base }).to_return do |req|
      path = req.uri.path.split("/contents/", 2).last
      dirs = files.keys.filter_map { |f| f.delete_prefix("#{path}/").split("/").first if f.start_with?("#{path}/") }.uniq
      next json_response(dirs.map { |name| { name: name, type: "dir" } }) if dirs.any?
      next json_response({}, 404) unless files.key?(path)
      content = files.fetch(path)
      json_response({ type: "file", size: content.bytesize, encoding: "base64", content: Base64.strict_encode64(content) })
    end
  end

  def translate(key_name, value, confirmed: true)
    entry = editor.create!(key: key_name, source: "Source", target: value)
    confirmed ? editor.change!(entry.id, source: entry.source, target: value, confirm: true, version: 1) : entry
  end

  it "requires a linked editor and a configured app, without exposing credentials" do
    get "#{url}.json"
    expect(response).to have_http_status(:forbidden)
    post "#{url}/publish.json", params: params_for_pr.merge(digest: "bad")
    expect(response).to have_http_status(:forbidden)
    sign_in(owner)
    get "#{url}.json"
    expect(response.parsed_body).to include("linked" => false, "directory" => "demo", "version" => "1.2")
    post "#{url}/verify.json", params: params_for_pr
    expect(response.parsed_body["code"]).to eq("login")
    account
    allow(SiteSetting).to receive(:enable_github_logins).and_return(false)
    post "#{url}/publish.json", params: params_for_pr.merge(digest: "guess")
    expect(response).to have_http_status(:forbidden)
    allow(SiteSetting).to receive(:enable_github_logins).and_return(true)
    allow(SiteSetting).to receive(:vslocalization_github_private_key).and_return("")
    post "#{url}/verify.json", params: params_for_pr
    expect(response.parsed_body["code"]).to eq("setup")
    get "#{url}.json"
    expect(response.parsed_body).to include("app_ready" => false, "linked" => true)
    expect(response.body).not_to include("PRIVATE KEY", "read-fixture")
  end

  it "rejects other installations, unrelated repos and path traversal and remembers only a verified fork" do
    account
    sign_in(owner)
    stub_connection
    post "#{url}/verify.json", params: params_for_pr
    expect(response.parsed_body).to eq("fork" => fork)
    get "#{url}.json"
    expect(response.parsed_body).to include("owner" => "Player", "repository" => "renamed-fork")
    stub_request(:get, api("repos/#{fork}/installation")).to_return(json_response(install.merge(account: { id: 88 })))
    post "#{url}/verify.json", params: params_for_pr
    expect(response.parsed_body["code"]).to eq("owner")
    stub_connection
    stub_request(:get, api("repos/#{fork}")).to_return(json_response(repo.merge(source: { full_name: "Player/other" })))
    post "#{url}/verify.json", params: params_for_pr
    expect(response.parsed_body["code"]).to eq("fork")
    stub_connection
    post "#{url}/preview.json", params: params_for_pr.merge(directory: "../config")
    expect(response.parsed_body["code"]).to eq("path")
    post "#{url}/preview.json", params: params_for_pr
    expect(response.parsed_body["code"]).to eq("empty")
  end

  it "previews a versioned upstream snapshot and publishes an atomic, reusable fork branch" do
    account
    sign_in(owner)
    stub_connection
    stub_upstream
    translated = translate("key", "新译文")
    translate("stone", "本模组石头")
    translate("game:stone", "石头")
    translate("game:fire", "火")
    translate("compat:stone", "兼容石头")
    translate("demo:label:part", "复合键")
    translate("demo:qualified", "显式前缀")
    translate("addon:handle", "柄")
    translate("draft", "草稿", confirmed: false)
    excluded = translate("excluded", "移出")
    editor.set_included!(excluded.id, included: false, version: excluded.version)
    root = "projects/assets/demo-mod/1.2"
    language = "#{root}/demo/lang/zh-cn.json"
    addon = "#{root}/addon/lang/zh-cn.json"
    files[language] = { "demo:key" => "旧", "keep" => "已有的", "game:fire" => "旧火" }.to_json
    files[addon] = { "handle" => "旧柄" }.to_json
    files["#{root}/demo/README.txt"] = "Old、Another\nExisting credit note\n"
    post "#{url}/preview.json", params: params_for_pr
    preview = response.parsed_body
    expect(preview.fetch("confirmed")).to eq(8)
    expect(preview.fetch("files").pluck("path")).to contain_exactly(language, "#{root}/demo/README.txt", addon, "#{root}/addon/README.txt")
    branch = "vsl-demo-#{preview.fetch("digest").first(16)}"
    ref_url = api("repos/#{fork}/git/ref/heads/#{branch}")
    head = nil
    stub_request(:get, ref_url).to_return { head ? json_response({ object: { sha: head } }) : json_response({}, 404) }
    stub_request(:post, api("repos/#{fork}/git/blobs")).to_return do |req|
      raw = Base64.strict_decode64(JSON.parse(req.body).fetch("content")).force_encoding(Encoding::UTF_8)
      sha = Digest::SHA1.hexdigest(raw)
      writes[sha] = raw
      json_response({ sha: sha }, 201)
    end
    stub_request(:post, api("repos/#{fork}/git/trees")).to_return do |req|
      body = JSON.parse(req.body)
      expect(body.fetch("base_tree")).to eq(tree)
      contents = body.fetch("tree").to_h { |row| [row.fetch("path"), writes.fetch(row.fetch("sha"))] }
      expect(JSON.parse(contents.fetch(language))).to eq(
        "demo:key" => "新译文", "keep" => "已有的", "stone" => "本模组石头", "game:stone" => "石头",
        "game:fire" => "火", "compat:stone" => "兼容石头", "demo:label:part" => "复合键",
        "demo:qualified" => "显式前缀"
      )
      expect(JSON.parse(contents.fetch(addon))).to eq("handle" => "柄")
      expect(contents.fetch("#{root}/demo/README.txt")).to eq("Old\nAnother\nExisting credit note\n#{new_credit}\n")
      json_response({ sha: "merged-tree" }, 201)
    end
    stub_request(:post, api("repos/#{fork}/git/commits")).with(body: hash_including(tree: "merged-tree", parents: [base])).to_return(json_response({ sha: commit }, 201))
    stub_request(:post, api("repos/#{fork}/git/refs")).with(body: { ref: "refs/heads/#{branch}", sha: commit }).to_return do
      head = commit
      json_response({ object: { sha: commit } }, 201)
    end
    branch_commit = stub_request(:get, api("repos/#{fork}/git/commits/#{commit}"))
    branch_commit.to_return(json_response({ tree: { sha: "merged-tree" }, parents: [{ sha: base }] }))
    2.times do
      post "#{url}/publish.json", params: params_for_pr.merge(digest: preview.fetch("digest"))
      expect(response.parsed_body).to eq("branch" => branch, "compare_url" => "https://github.com/#{upstream}/compare/main...Player:renamed-fork:#{branch}?expand=1")
    end
    expect(a_request(:post, api("repos/#{fork}/git/refs"))).to have_been_made.once
    branch_commit.to_return(json_response({ tree: { sha: "unrelated" }, parents: [{ sha: base }] }))
    post "#{url}/publish.json", params: params_for_pr.merge(digest: preview.fetch("digest"))
    expect(response.parsed_body["code"]).to eq("branch")
    editor.change!(translated.id, source: "Source", target: "审核后的修改", version: translated.version, confirm: true)
    post "#{url}/publish.json", params: params_for_pr.merge(digest: preview.fetch("digest"))
    expect(response.parsed_body["code"]).to eq("stale")
  end

  it "previews a new version with qualified keys under the actual mod ID and detects stale game directories" do
    account
    sign_in(owner)
    stub_connection
    stub_upstream
    translate("game:worldattribute-eclipseChat", "聊天消息")
    translate("game:incontainer-item-potionportion-archer-weak", "弱效射手药剂")
    root = "projects/assets/demo-mod/1.2"
    post "#{url}/preview.json", params: params_for_pr.merge(authors: "")
    expect(response.parsed_body.fetch("files")).to eq([{ "path" => "#{root}/demo/lang/zh-cn.json", "changed" => 2 }])
    digest = response.parsed_body.fetch("digest")

    files["#{root}/Game/lang/zh-cn.json"] = { "worldattribute-eclipseChat" => "旧译文" }.to_json
    post "#{url}/preview.json", params: params_for_pr
    expect(response.parsed_body["code"]).to eq("reserved_domain")
    post "#{url}/publish.json", params: params_for_pr.merge(authors: "", digest: digest)
    expect(response.parsed_body["code"]).to eq("reserved_domain")
    expect(a_request(:post, api("repos/#{fork}/git/blobs"))).not_to have_been_made

  end

  it "publishes the base-game dictionary and credits only under the selected game version" do
    allow(self).to receive(:project_version).and_return("1.23.0-pre.2")
    account
    sign_in(owner)
    stub_connection
    stub_upstream
    project.update!(mod_id: "game")
    version = "1.23.0-pre.2"
    root = "projects/game/#{version}/assets/game"
    language = "#{root}/lang/zh-cn.json"
    files[language] = %q({"Contents:":"旧","keep":"保留","Contents:":"后值",})
    files["#{root}/README.txt"] = "Old\n"
    translate("Contents:", "内容：")
    translate("stone", "石头")
    translate("game:qualified", "新")
    translate("draft", "草稿", confirmed: false)
    # Legacy English labels contain colons and line endings as part of the actual lookup key.
    literal = "When eaten: {0} sat\n"
    project.entries.create!(key: literal, source: literal, target: "食用后：{0}\n", confirmed: true)
    params = params_for_pr.except(:directory).merge(version: version)
    get "#{url}.json"
    expect(response.parsed_body).to include("directory" => "game", "version" => version)
    post "#{url}/preview.json", params: params
    expect(response.parsed_body.fetch("files")).to contain_exactly(
      { "path" => language, "changed" => 4 }, { "path" => "#{root}/README.txt", "changed" => 1 }
    )
    digest = response.parsed_body.fetch("digest")
    branch = "vsl-game-#{digest.first(16)}"
    stub_request(:get, api("repos/#{fork}/git/ref/heads/#{branch}")).to_return(json_response({}, 404))
    stub_request(:post, api("repos/#{fork}/git/blobs")).to_return do |req|
      value = Base64.strict_decode64(JSON.parse(req.body).fetch("content")).force_encoding(Encoding::UTF_8)
      sha = Digest::SHA1.hexdigest(value)
      writes[sha] = value
      json_response({ sha: sha }, 201)
    end
    stub_request(:post, api("repos/#{fork}/git/trees")).to_return do |req|
      paths = JSON.parse(req.body).fetch("tree").to_h { |row| [row.fetch("path"), writes.fetch(row.fetch("sha"))] }
      expect(paths.keys).to contain_exactly(language, "#{root}/README.txt")
      expect(paths.fetch("#{root}/README.txt")).to eq("Old\n#{new_credit}\n")
      expect(JSON.parse(paths.fetch(language))).to eq(
        "Contents:" => "内容：", "keep" => "保留", "stone" => "石头", "game:qualified" => "新",
        literal => "食用后：{0}\n"
      )
      json_response({ sha: tree }, 201)
    end
    stub_request(:post, api("repos/#{fork}/git/commits")).to_return(json_response({ sha: commit }, 201))
    stub_request(:post, api("repos/#{fork}/git/refs")).to_return(json_response({ object: { sha: commit } }, 201))
    post "#{url}/publish.json", params: params.merge(digest: digest)
    expect(response.parsed_body.fetch("branch")).to eq(branch)
    post "#{url}/preview.json", params: params.merge(version: "1.23.0-pre.3")
    expect(response.parsed_body["code"]).to eq("version")
    post "#{url}/preview.json", params: params.merge(version: "../outside")
    expect(response.parsed_body["code"]).to eq("path")
  end

  it "reports no differences, invalid upstream files and GitHub rate limits" do
    account
    sign_in(owner)
    stub_connection
    stub_upstream
    translate("key", "相同")
    path = "projects/assets/demo-mod/1.2/demo/lang/zh-cn.json"
    files[path] = { key: "相同" }.to_json
    post "#{url}/preview.json", params: params_for_pr.merge(authors: "")
    expect(response.parsed_body.fetch("files")).to be_empty
    files[path] = "invalid"
    post "#{url}/preview.json", params: params_for_pr
    expect(response.parsed_body["code"]).to eq("file")
    stub_request(:get, api("repos/#{fork}/installation")).to_return(json_response({ message: "API rate limit exceeded" }, 403))
    post "#{url}/verify.json", params: params_for_pr
    expect(response.parsed_body["code"]).to eq("rate")
  end
end
