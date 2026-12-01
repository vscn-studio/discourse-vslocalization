# frozen_string_literal: true

module ::DiscourseVsLocalization
  class GithubRepository
    REPO = GithubFork::UPSTREAM
    BRANCH = "heads/#{GithubFork::BASE}"

    def initialize
      @texts = {}
    end

    def head
      client.get("repos/#{REPO}/git/ref/#{BRANCH}").object.sha
    end

    def files(commit)
      @tree = client.git_commit(REPO, commit).tree.sha
      listing = client.tree(REPO, @tree, recursive: true)
      files = {}
      if listing.truncated
        walk(@tree, "", files)
      else
        listing.tree.each { |item| add_file(files, item.path, item) }
      end
      files
    end

    def text(sha)
      return if sha.nil?
      return @texts[sha] if @texts.key?(sha)
      blob = client.blob(REPO, sha)
      unless blob.encoding == "base64" && blob.size <= GithubExport::MAX_BLOB_BYTES
        raise GithubFork::Error, "file"
      end
      @texts.shift if @texts.size >= 4
      @texts[sha] = Base64.decode64(blob.content).force_encoding(Encoding::UTF_8)
    end

    def prepare_commit(parent, changes, date)
      tree = changes.map do |change|
        sha = client.create_blob(REPO, Base64.strict_encode64(change.fetch(:content)), "base64")
        change[:blob] = sha
        { path: change.fetch(:path), mode: "100644", type: "blob", sha: sha }
      end
      new_tree = client.create_tree(REPO, tree, base_tree: @tree).sha
      client.create_commit(REPO, "Sync confirmed Discourse translations (#{date})", new_tree, parent).sha
    end

    def advance!(sha)
      client.update_ref(REPO, BRANCH, sha, false)
    end

    def ancestor?(commit, head)
      %w[identical ahead].include?(client.compare(REPO, commit, head, per_page: 1).status)
    end

    private

    def client
      return @client if @client && @refresh_at.future?
      app = GithubFork.app_client
      install = app.find_repository_installation(REPO)
      raise GithubFork::Error, "permission" unless install.permissions.contents == "write"
      token = app.create_app_installation_access_token(
        install.id, repositories: [REPO.split("/").last], permissions: { contents: "write" }
      )
      @refresh_at = 50.minutes.from_now
      @client = Octokit::Client.new(**GithubFork::OPTIONS, access_token: token.token)
    end

    def add_file(files, path, item)
      return unless path.start_with?("projects/assets/", "projects/game/") && path.match?(%r{/lang/[^/]+\.json\z})
      raise GithubFork::Error, "file" unless item.type == "blob" && %w[100644 100755].include?(item.mode)
      files[path] = item.sha
    end

    # GitHub can truncate a recursive response. Never interpret a partial tree as file deletions.
    def walk(sha, prefix, files)
      listing = client.tree(REPO, sha)
      raise GithubFork::Error, "file" if listing.truncated
      listing.tree.each do |item|
        path = "#{prefix}#{item.path}"
        if item.type == "tree"
          relevant = path == "projects" || path == "projects/assets" || path == "projects/game" ||
            path.start_with?("projects/assets/", "projects/game/")
          walk(item.sha, "#{path}/", files) if relevant && path.count("/") < 6
        else
          add_file(files, path, item)
        end
      end
    end
  end
end
