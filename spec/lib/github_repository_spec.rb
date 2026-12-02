# frozen_string_literal: true

require "rails_helper"
require "webmock/rspec"

RSpec.describe DiscourseVsLocalization::GithubRepository do
  subject(:repo) { described_class.new }

  let(:root) { "https://api.github.com/repos/vscn-studio/VintageStory-Chinese-Language-Package" }
  let(:auth) { { "Authorization" => "token repository-installation" } }
  let(:key) { OpenSSL::PKey::RSA.generate(2048) }
  let(:head) { "1" * 40 }
  let(:tree) { "2" * 40 }
  let(:blob) { "3" * 40 }
  let(:commit) { "4" * 40 }
  let(:path) { "projects/assets/demo/1/demo/lang/zh-cn.json" }
  let(:readme) { "projects/assets/demo/1/demo/README.txt" }
  let(:entry) { { path: path, mode: "100644", type: "blob", sha: blob } }

  before do
    allow(SiteSetting).to receive_messages(
      enable_github_logins: false, vslocalization_github_app_slug: "",
      vslocalization_github_app_id: "11", vslocalization_github_private_key: key.to_pem
    )
    stub_request(:get, "#{root}/installation").to_return do |req|
      claims, = JWT.decode(req.headers.fetch("Authorization").split.last, key.public_key, true, algorithm: "RS256")
      expect(claims.fetch("iss")).to eq("11")
      json({ id: 8, permissions: { contents: "write" } })
    end
    stub_request(:post, "https://api.github.com/app/installations/8/access_tokens").with(
      body: { repositories: ["VintageStory-Chinese-Language-Package"], permissions: { contents: "write" } }
    ).to_return(json({ token: "repository-installation" }, 201))
  end

  def json(data, status = 200)
    { status: status, headers: { "Content-Type" => "application/json" }, body: data.to_json }
  end

  it "reads main by SHA and writes one fast-forward commit on the authorized upstream" do
    content = { "demo" => "译文" }.to_json
    encoded = Base64.strict_encode64(content)
    stub_request(:get, "#{root}/git/ref/heads/main").with(headers: auth).to_return(json({ object: { sha: head } }))
    stub_request(:get, "#{root}/git/commits/#{head}").with(headers: auth).to_return(json({ tree: { sha: tree } }))
    stub_request(:get, "#{root}/git/trees/#{tree}").with(headers: auth, query: { recursive: "true" }).to_return(
      json({ truncated: false, tree: [entry, entry.merge(path: readme, sha: "credit"), entry.merge(path: "README.md")] })
    )
    stub_request(:get, "#{root}/git/blobs/#{blob}").with(headers: auth).to_return(
      json({ encoding: "base64", size: content.bytesize, content: encoded })
    )
    expect(repo.head).to eq(head)
    expect(repo.files(head)).to eq(path => blob, readme => "credit")
    expect(repo.text(blob)).to eq(content)
    stub_request(:post, "#{root}/git/blobs").with(headers: auth, body: { encoding: "base64", content: encoded })
      .to_return(json({ sha: blob }, 201))
    stub_request(:post, "#{root}/git/trees").with(headers: auth, body: { base_tree: tree, tree: [entry] })
      .to_return(json({ sha: "new-tree" }, 201))
    stub_request(:post, "#{root}/git/commits").with(
      headers: auth, body: hash_including(tree: "new-tree", parents: [head])
    ).to_return(json({ sha: commit }, 201))
    change = { path: path, content: content }
    expect(repo.prepare_commit(head, [change], "2026-12-01")).to eq(commit)
    expect(change[:blob]).to eq(blob)
    advance = stub_request(:patch, "#{root}/git/refs/heads/main").with(headers: auth, body: { sha: commit, force: false })
      .to_return(json({ object: { sha: commit } }))
    repo.advance!(commit)
    expect(advance).to have_been_requested.once
    stub_request(:get, "#{root}/compare/#{commit}...#{head}").with(headers: auth, query: { per_page: "1" })
      .to_return(json({ status: "ahead" }))
    expect(repo.ancestor?(commit, head)).to be(true)
  end

  it "walks truncated trees and refuses to infer file deletions from a partial response" do
    stub_request(:get, "#{root}/git/commits/#{head}").to_return(json({ tree: { sha: tree } }))
    stub_request(:get, "#{root}/git/trees/#{tree}").with(query: { recursive: "true" }).to_return(
      json({ truncated: true, tree: [] })
    )
    parts = path.split("/")
    current = tree
    parts[0...-1].each do |part|
      child = "#{current}x"
      items = [{ path: part, type: "tree", sha: child }]
      items << entry.merge(path: "README.txt", sha: "credit") if part == "lang"
      stub_request(:get, "#{root}/git/trees/#{current}").to_return(json({ truncated: false, tree: items }))
      current = child
    end
    last = stub_request(:get, "#{root}/git/trees/#{current}")
    last.to_return(json({ truncated: false, tree: [entry.merge(path: parts.last)] }))
    expect(repo.files(head)).to eq(path => blob, readme => "credit")
    last.to_return(json({ truncated: true, tree: [] }))
    expect { repo.files(head) }.to raise_error(DiscourseVsLocalization::GithubFork::Error) { |e| expect(e.code).to eq("file") }
  end

  it "reports missing write permission and GitHub rate limits for the next poll" do
    SiteSetting.vslocalization_enabled = SiteSetting.vslocalization_repository_sync_enabled = true
    sync = DiscourseVsLocalization::RepositorySync.new(repo)
    installation = stub_request(:get, "#{root}/installation")
    installation.to_return(json({ id: 8, permissions: { contents: "read" } }))
    sync.run
    code = DiscourseVsLocalization::RepositorySync::ERROR
    expect(PluginStore.get(DiscourseVsLocalization::PLUGIN_NAME, code)).to eq("permission")
    installation.to_return(json({ message: "API rate limit exceeded" }, 429))
    sync.run
    expect(PluginStore.get(DiscourseVsLocalization::PLUGIN_NAME, code)).to eq("rate")
  end

  it "distinguishes a missing app installation, a failed token exchange and an inaccessible main ref" do
    SiteSetting.vslocalization_enabled = SiteSetting.vslocalization_repository_sync_enabled = true
    missing = json({ message: "Not Found" }, 404)
    installation = "repos/vscn-studio/VintageStory-Chinese-Language-Package/installation"
    token = "app/installations/8/access_tokens"
    ref = "repos/vscn-studio/VintageStory-Chinese-Language-Package/git/ref/heads/main"
    stub_request(:get, "#{root}/installation").to_return(missing, json({ id: 8, permissions: { contents: "write" } }))
    stub_request(:post, "https://api.github.com/#{token}").to_return(missing, json({ token: "repository-installation" }, 201))
    stub_request(:get, "https://api.github.com/#{ref}").with(headers: auth).to_return(missing)
    { "app_installation" => installation, "installation_token" => token, "main_ref" => ref }.each do |code, resource|
      DiscourseVsLocalization::RepositorySync.new.run
      expect(PluginStore.get(DiscourseVsLocalization::PLUGIN_NAME, DiscourseVsLocalization::RepositorySync::ERROR))
        .to eq("code" => code, "resource" => resource)
    end
  end

  it "reports the failing Git object or write endpoint after authentication" do
    missing = json({ message: "Not Found" }, 404)
    stub_request(:get, "#{root}/git/commits/#{head}").with(headers: auth).to_return(json({ tree: { sha: tree } }))
    stub_request(:get, "#{root}/git/trees/#{tree}").with(headers: auth, query: { recursive: "true" }).to_return(missing)
    stub_request(:get, "#{root}/git/blobs/#{blob}").with(headers: auth).to_return(missing)
    stub_request(:patch, "#{root}/git/refs/heads/main").with(headers: auth).to_return(missing)
    expect { repo.files(head) }.to raise_error(described_class::MissingResource) { |e|
      expect(e).to have_attributes(code: "git_read", resource: "git/trees/#{tree}")
    }
    expect { repo.text(blob) }.to raise_error(described_class::MissingResource) { |e|
      expect(e).to have_attributes(code: "git_read", resource: "git/blobs/#{blob}")
    }
    expect { repo.advance!(commit) }.to raise_error(described_class::MissingResource) { |e|
      expect(e).to have_attributes(code: "git_write", resource: "git/refs/heads/main")
    }
  end
end
