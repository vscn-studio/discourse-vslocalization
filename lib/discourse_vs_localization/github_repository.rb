# frozen_string_literal: true

module ::DiscourseVsLocalization
  class GithubRepository
    REPO = GithubFork::UPSTREAM
    BRANCH = "heads/#{GithubFork::BASE}"

    class MissingResource < StandardError
      attr_reader :code, :resource

      def initialize(code, resource)
        @code = code
        @resource = resource
        super("GitHub 404: #{resource}")
      end
    end

    def initialize
      @texts = {}
    end

    def head
      ref = "repos/#{REPO}/git/ref/#{BRANCH}"
      request("main_ref", ref) { client.get(ref).object.sha }
    end

    def files(commit)
      @tree = request("git_read", "git/commits/#{commit}") { client.git_commit(REPO, commit).tree.sha }
      listing = read_tree(@tree, recursive: true)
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
      blob = request("git_read", "git/blobs/#{sha}") { client.blob(REPO, sha) }
      unless blob.encoding == "base64" && blob.size <= GithubExport::MAX_BLOB_BYTES
        raise GithubFork::Error, "file"
      end
      @texts.shift if @texts.size >= 4
      @texts[sha] = Base64.decode64(blob.content).force_encoding(Encoding::UTF_8)
    end

    def prepare_commit(parent, changes, date)
      tree = changes.map do |change|
        sha = request("git_write", "git/blobs") do
          client.create_blob(REPO, Base64.strict_encode64(change.fetch(:content)), "base64")
        end
        change[:blob] = sha
        { path: change.fetch(:path), mode: "100644", type: "blob", sha: sha }
      end
      new_tree = request("git_write", "git/trees") { client.create_tree(REPO, tree, base_tree: @tree).sha }
      request("git_write", "git/commits") do
        client.create_commit(REPO, "Sync confirmed Discourse translations (#{date})", new_tree, parent).sha
      end
    end

    def advance!(sha)
      request("git_write", "git/refs/#{BRANCH}") { client.update_ref(REPO, BRANCH, sha, false) }
    end

    def ancestor?(commit, head)
      comparison = request("git_read", "compare/#{commit}...#{head}") { client.compare(REPO, commit, head, per_page: 1) }
      %w[identical ahead].include?(comparison.status)
    end

    private

    def client
      return @client if @client && @refresh_at.future?
      app = GithubFork.app_client
      install = request("app_installation", "repos/#{REPO}/installation") { app.find_repository_installation(REPO) }
      raise GithubFork::Error, "permission" unless install.permissions.contents == "write"
      token = request("installation_token", "app/installations/#{install.id}/access_tokens") do
        app.create_app_installation_access_token(
          install.id, repositories: [REPO.split("/").last], permissions: { contents: "write" }
        )
      end
      @refresh_at = 50.minutes.from_now
      @client = Octokit::Client.new(**GithubFork::OPTIONS, access_token: token.token)
    end

    def request(code, resource)
      yield
    rescue Octokit::NotFound
      raise MissingResource.new(code, resource)
    end

    def read_tree(sha, **options)
      request("git_read", "git/trees/#{sha}") { client.tree(REPO, sha, **options) }
    end

    def add_file(files, path, item)
      return unless path.start_with?("projects/assets/", "projects/game/")
      return unless path.match?(%r{/lang/[^/]+\.json\z}) ||
        path.match?(%r{\Aprojects/(?:assets/[^/]+/[^/]+/[^/]+|game/[^/]+/assets/game)/README\.txt\z})
      raise GithubFork::Error, "file" unless item.type == "blob" && %w[100644 100755].include?(item.mode)
      files[path] = item.sha
    end

    # GitHub can truncate a recursive response. Never interpret a partial tree as file deletions.
    def walk(sha, prefix, files)
      listing = read_tree(sha)
      raise GithubFork::Error, "file" if listing.truncated
      listing.tree.each do |item|
        path = "#{prefix}#{item.path}"
        add_file(files, path, item)
        if item.type == "tree"
          relevant = path == "projects" || path == "projects/assets" || path == "projects/game" ||
            path.start_with?("projects/assets/", "projects/game/")
          walk(item.sha, "#{path}/", files) if relevant && path.count("/") < 6
        end
      end
    end
  end
end
