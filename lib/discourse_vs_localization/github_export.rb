# frozen_string_literal: true

require "base64"
require "digest"

module ::DiscourseVsLocalization
  class GithubExport
    UPSTREAM = GithubFork::UPSTREAM
    BASE = GithubFork::BASE
    SEGMENT = /\A[A-Za-z0-9][A-Za-z0-9._+-]{0,99}\z/
    MAX_BLOB_BYTES = 100.megabytes

    def initialize(project, fork, directory:, version:, authors:)
      @project, @fork = project, fork
      @directory = project.base_game? ? "game" : directory
      @version = version
      raise GithubFork::Error, "language" unless project.target_language == "zh-cn"
      raise GithubFork::Error, "path" unless [@directory, version, project.mod_id].all? { |s| s.is_a?(String) && SEGMENT.match?(s) }
      raise GithubFork::Error, "authors" unless authors.is_a?(String) && authors.size <= 500 && !authors.match?(/[[:cntrl:]]/)
      @authors = names(authors)
    end

    def preview
      @files = {}
      rows = @project.entries.included.where(confirmed: true).order(:key).pluck(:key, :target, :explicit_key_prefix)
      raise GithubFork::Error, "empty" if rows.empty?
      @base = @fork.reader.get("repos/#{UPSTREAM}/git/ref/heads/#{BASE}").object.sha
      merge_translations(rows)
      @digest = Digest::SHA256.hexdigest([@project.id, @fork.name, @base, @directory, @version, @files].to_json)
      {
        base_sha: @base, digest: @digest, confirmed: rows.size,
        files: @files.map { |path, data| { path: path, changed: data[:changed] } }
      }
    end

    def publish!(digest)
      preview
      raise GithubFork::Error, "stale" unless digest == @digest
      raise GithubFork::Error, "unchanged" if @files.empty?
      client = @fork.client
      repo = @fork.name
      branch = "vsl-#{@project.mod_id}-#{@digest.first(16)}"
      tree = @fork.reader.git_commit(UPSTREAM, @base).tree.sha
      changes = @files.map do |path, data|
        blob = client.create_blob(repo, Base64.strict_encode64(data[:content]), "base64")
        { path: path, mode: "100644", type: "blob", sha: blob }
      end
      tree_sha = client.create_tree(repo, changes, base_tree: tree).sha
      existing = branch_head(branch)
      unless existing
        commit = client.create_commit(repo, "Localize #{@project.mod_id} #{@version} (zh-cn)", tree_sha, @base)
        begin
          client.create_ref(repo, "heads/#{branch}", commit.sha)
        rescue Octokit::UnprocessableEntity, Octokit::Conflict
          existing = branch_head(branch)
          raise unless existing
        end
      end
      if existing
        head = client.git_commit(repo, existing)
        unless head.tree.sha == tree_sha && head.parents.map(&:sha) == [@base]
          raise GithubFork::Error, "branch"
        end
      end
      owner, repository = repo.split("/")
      head = "#{owner}:#{repository}:#{branch}"
      { branch: branch, compare_url: "https://github.com/#{UPSTREAM}/compare/#{BASE}...#{head}?expand=1" }
    end

    private

    def branch_head(branch)
      @fork.client.get("repos/#{@fork.name}/git/ref/heads/#{branch}").object.sha
    rescue Octokit::NotFound
      nil
    end

    def read_file(path)
      begin
        file = @fork.reader.contents(UPSTREAM, path: path, ref: @base)
      rescue Octokit::NotFound
        return nil
      end
      raise GithubFork::Error, "file" unless file.respond_to?(:type) && file.type == "file" && file.size <= MAX_BLOB_BYTES
      file = @fork.reader.blob(UPSTREAM, file.sha) if file.encoding == "none"
      raise GithubFork::Error, "file" unless file.encoding == "base64" && file.content.is_a?(String)
      text = Base64.decode64(file.content).force_encoding(Encoding::UTF_8)
      raise GithubFork::Error, "file" unless text.valid_encoding?
      text
    end

    def upstream_domains(root)
      listing = @fork.reader.contents(UPSTREAM, path: root, ref: @base)
      raise GithubFork::Error, "file" unless listing.is_a?(Array)
      listing.filter_map { |item| item.name if item.type == "dir" && SEGMENT.match?(item.name) }
    rescue Octokit::NotFound
      []
    end

    def merge_translations(rows)
      game = @project.base_game?
      root = game ? "projects/game/#{@version}/assets" : "projects/assets/#{@directory}/#{@version}"
      translations = {}
      matched = Set.new
      existing = {}
      updates = Hash.new { |h, domain| h[domain] = {} }
      rows.each do |key, target, _|
        unless game
          domain, _, local = key.partition(":")
          raise GithubFork::Error, "domain" unless SEGMENT.match?(domain) && local.present?
        end
        translations[key] = target
      end
      domains = game ? ["game"] : upstream_domains(root)
      domains.each do |domain|
        text = read_file("#{root}/#{domain}/lang/zh-cn.json")
        next unless text
        raise GithubFork::Error, "reserved_domain" if !game && domain.casecmp?("game")
        values = LanguageFile.parse(text)
        existing[domain] = [text, values]
        # A mod's own dictionary can contain qualified game: keys as well as local keys.
        values.each_key do |stored|
          key = stored.include?(":") ? stored : "#{domain}:#{stored}"
          next unless translations.key?(key)
          updates[domain][stored] = translations.fetch(key)
          matched.add(key)
        end
      end
      rows.each do |key, target, prefixed|
        next if matched.include?(key)
        domain, _, local = key.partition(":")
        # The packer uses the directory as the mod ID. Foreign namespaces belong in the JSON key.
        stored = !prefixed && domain == @project.mod_id && !local.include?(":") ? local : key
        updates[@project.mod_id][stored] = target
      end
      updates.sort.each do |domain, edits|
        text, values = existing.fetch(domain) { [nil, {}] }
        write_language("#{root}/#{domain}/lang/zh-cn.json", text, values, edits)
        merge_authors("#{root}/#{domain}/README.txt") if @authors.any?
      end
    rescue JSON::ParserError
      raise GithubFork::Error, "file"
    end

    def write_language(path, original, values, edits)
      changed = edits.count { |key, target| values[key] != target }
      return if changed.zero?
      indent = original&.match(/^[ \t]+(?=")/)&.to_s || "  "
      content = JSON.pretty_generate(values.merge(edits), indent: indent) + "\n"
      content = content.gsub("\n", "\r\n") if original&.include?("\r\n")
      content = "\uFEFF#{content}" if original&.start_with?("\uFEFF")
      raise GithubFork::Error, "file" if content.bytesize > MAX_BLOB_BYTES
      @files[path] = { changed: changed, content: content }
    end

    def names(value)
      value.split(/[、,，]/).map(&:strip).reject(&:empty?).uniq
    end

    def merge_authors(path)
      original = read_file(path)
      lines = original.to_s.delete_prefix("\uFEFF").lines
      index = lines.index(&:present?) || 0
      credited = names(lines[index].to_s)
      additions = @authors - credited
      return if additions.empty?
      ending = original&.include?("\r\n") ? "\r\n" : "\n"
      lines[index] = (credited + additions).join("、") + ending
      content = lines.join
      content = "\uFEFF#{content}" if original&.start_with?("\uFEFF")
      @files[path] = { changed: additions.size, content: content }
    end
  end
end
