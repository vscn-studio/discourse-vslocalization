# frozen_string_literal: true

module ::DiscourseVsLocalization
  class RepositorySync
    DISCOVERY = "repository-discovery"
    ERROR = "repository-sync-error"
    EXPORT_DAY = "repository-export-day"
    PENDING_PUSH = "repository-pending-push"

    def self.enabled?
      SiteSetting.vslocalization_enabled && SiteSetting.vslocalization_repository_sync_enabled
    end

    def initialize(repo = GithubRepository.new)
      @repo = repo
    end

    def run(project_id: nil)
      return unless self.class.enabled?
      result = nil
      locked = RepositoryBinding.exclusive do
        result = project_id ? push_version(project_id) : synchronize
      end
      locked ? result : { error: "busy" }
    rescue GithubRepository::MissingResource => e
      record_error(e.code, resource: e.resource)
    rescue GithubFork::Error => e
      record_error(e.code)
    rescue Octokit::TooManyRequests, Octokit::TooManyLoginAttempts
      record_error("rate")
    rescue Octokit::Unauthorized, Octokit::Forbidden
      record_error("access")
    rescue Octokit::Conflict, Octokit::UnprocessableEntity
      record_error("ref")
    rescue Octokit::ClientError => e
      record_error(e.response_status == 429 ? "rate" : "api")
    rescue Octokit::Error, Faraday::Error, Timeout::Error
      record_error("api")
    end

    private

    def push_version(project_id)
      binding = RepositoryBinding.find_by(project_id: project_id)
      return { error: "unbound" } unless binding
      head = @repo.head
      recover_push(head)
      binding.reload
      change = sync_binding(binding, head, @repo.files(head), publish: true)
      return { error: "unbound" } unless RepositoryBinding.exists?(binding.id)
      binding.reload
      return { error: binding.last_error } if binding.last_error
      return { error: "missing" } if binding.missing?
      return { status: binding.conflicts.any? ? "conflicts" : "unchanged" } unless change
      commit = publish!(head, [change], Time.current.utc.to_date.iso8601, scheduled: false)
      { status: "pushed", commit: commit }
    rescue ActiveRecord::RecordNotFound
      raise if RepositoryBinding.exists?(project_id: project_id)
      { error: "unbound" }
    end

    def synchronize
      head = @repo.head
      recover_push(head)
      now = Time.current.utc
      day = now.to_date.iso8601
      due = now.hour >= SiteSetting.vslocalization_repository_push_hour_utc &&
        PluginStore.get(PLUGIN_NAME, EXPORT_DAY) != day
      discovery = PluginStore.get(PLUGIN_NAME, DISCOVERY) || {}
      bindings = RepositoryBinding.all
      pending_mods = Array(discovery["pending_mods"])
      confirmed_legacy = pending_mods.any? && Project.where(version: nil, mod_id: pending_mods).count < pending_mods.size
      discover_versions = discovery["head"] != head || !discovery.key?("versions") || confirmed_legacy
      if !discover_versions && !due && !bindings.where("last_read_commit IS DISTINCT FROM ?", head).exists?
        clear_error
        return
      end
      files = @repo.files(head)
      discover(files, discovery, head) if discover_versions
      changes = bindings.includes(:project).find_each.filter_map do |binding|
        sync_binding(binding, head, files, publish: due)
      end
      if due
        if changes.empty?
          PluginStore.set(PLUGIN_NAME, EXPORT_DAY, day)
        else
          publish!(head, changes, day)
        end
      end
      clear_error
    end

    def sync_binding(binding, head, files, publish:)
      merge = RepositoryMerge.new(binding)
      path = binding.language_path("zh-cn")
      if binding.last_read_commit != head
        source = files[binding.language_path(binding.project.source_language)]
        merge.pull!(@repo, head, source, files[path])
      end
      return unless publish && !binding.missing?
      # Capture the workspace version before reading its confirmed entries.
      binding.reload
      stamp = binding.project.updated_at
      content = merge.outbound(@repo.text(binding.target_blob))
      edits = []
      edits << { path: path, content: content } if content
      if content || binding.target_blob
        authors = merge.contributors
        readme = "#{binding.asset_path}/README.txt"
        if authors.any?
          credits = TranslationCredits.merge(@repo.text(files[readme]), authors)
          edits << { path: readme, content: credits[:content] } if credits
        elsif !files.key?(readme) && (content || binding.last_push_commit)
          # A deleted forum account can leave a published translation without a known author.
          edits << { path: readme, content: "" }
        end
      end
      if edits.empty?
        binding.update!(last_error: nil) if binding.last_error
        return
      end
      raise GithubFork::Error, "file" if edits.any? { |edit| edit[:content].bytesize > GithubExport::MAX_BLOB_BYTES }
      { binding: binding, updated_at: stamp, binding_stamp: binding.updated_at, files: edits }
    rescue ActiveRecord::RecordNotFound
      raise if RepositoryBinding.exists?(binding.id)
      nil
    rescue JSON::ParserError, EncodingError, ActiveRecord::RecordInvalid
      binding.record_error!("file")
      nil
    rescue GithubFork::Error => e
      raise unless %w[file game_snapshot].include?(e.code)
      binding.record_error!(e.code)
      nil
    end

    def discover(files, previous, head)
      found = Hash.new { |h, key| h[key] = Set.new }
      source = SiteSetting.vslocalization_source_language.downcase.tr("_", "-")
      source = "en" if source == "zh-cn"
      filenames = ["#{source}.json", "zh-cn.json"]
      files.each_key do |path|
        parts = path.split("/")
        next unless parts.length == 7 && parts[0] == "projects" && parts[5] == "lang"
        next unless filenames.include?(parts.last)
        if parts[1] == "assets" && parts[4] != "game"
          directory, version, mod_id = parts[2, 3]
        elsif parts[1] == "game" && parts[3, 2] == %w[assets game]
          directory = mod_id = "game"
          version = parts[2]
        else
          next
        end
        next unless /\A[a-z][a-z0-9]{0,63}\z/.match?(mod_id) &&
          [directory, version].all? { |s| GithubExport::SEGMENT.match?(s) }
        found[[mod_id, version]] << directory
      end
      seen = previous.fetch("versions", []).to_set
      # Carry forward deletions made while discovery tracked whole mods.
      legacy_mods = Array(previous["ids"]) | Array(previous["pending_mods"])
      deleted_mods = Array(previous["deleted_mods"]) | (legacy_mods - Project.where(mod_id: legacy_mods).distinct.pluck(:mod_id))
      unversioned = Project.where(version: nil).pluck(:mod_id).to_set
      pending_mods = Set.new
      found.each do |(mod_id, version), directories|
        key = "#{mod_id}/#{version}"
        if unversioned.include?(mod_id)
          pending_mods << mod_id
          next
        end
        next unless directories.one? && seen.add?(key)
        next if deleted_mods.include?(mod_id)
        next if Project.exists?(mod_id: mod_id, version: version)
        Project.transaction do
          project = Project.create!(mod_id: mod_id, version: version, source_language: source, target_language: "zh-cn")
          RepositoryBinding.create!(project: project, directory: directories.first, version: version)
        end
      rescue ActiveRecord::RecordNotUnique
        raise unless Project.exists?(mod_id: mod_id, version: version)
      end
      PluginStore.set(PLUGIN_NAME, DISCOVERY, {
        "head" => head, "versions" => seen.to_a, "deleted_mods" => deleted_mods, "pending_mods" => pending_mods.to_a
      })
    end

    def publish!(parent, changes, day, scheduled: true)
      files = changes.flat_map { |change| change.fetch(:files) }
      commit = @repo.prepare_commit(parent, files, day)
      blobs = files.to_h { |file| [file.fetch(:path), file.fetch(:blob)] }
      # GitHub can accept the ref update even when the response never reaches this worker.
      push = {
        "parent" => parent, "commit" => commit, "day" => day, "scheduled" => scheduled,
        "blobs" => changes.to_h do |change|
          binding = change.fetch(:binding)
          [binding.id.to_s, blobs.fetch(binding.language_path("zh-cn"), binding.target_blob)]
        end
      }
      PluginStore.set(PLUGIN_NAME, PENDING_PUSH, push)
      RepositoryBinding.transaction do
        # Keep locks only for final validation and the fast-forward, not blob uploads.
        projects = Project.where(id: changes.map { |c| c[:binding].project_id }).order(:id).lock.index_by(&:id)
        changes.each do |change|
          link = change.fetch(:binding)
          project = projects[link.project_id]
          raise GithubFork::Error, "stale" unless project && project.updated_at == change[:updated_at] &&
            link.reload.updated_at == change[:binding_stamp]
        end
        raise GithubFork::Error, "stale" unless self.class.enabled?
        @repo.advance!(commit)
        finish_push(push)
      end
      commit
    end

    def recover_push(head)
      push = PluginStore.get(PLUGIN_NAME, PENDING_PUSH)
      return unless push
      landed = head == push["commit"] ||
        (head != push["parent"] && @repo.ancestor?(push["commit"], head))
      if landed
        RepositoryBinding.transaction { finish_push(push) }
      else
        PluginStore.remove(PLUGIN_NAME, PENDING_PUSH)
      end
    end

    def finish_push(push)
      push.fetch("blobs").each do |id, blob|
        RepositoryBinding.where(id: id).update_all(
          target_blob: blob, last_push_commit: push.fetch("commit"), last_read_commit: push.fetch("commit"),
          last_read_at: Time.current, last_error: nil, updated_at: Time.current
        )
      end
      PluginStore.set(PLUGIN_NAME, EXPORT_DAY, push.fetch("day")) if push.fetch("scheduled", true)
      PluginStore.remove(PLUGIN_NAME, PENDING_PUSH)
    end

    def record_error(code, resource: nil)
      error = resource ? { "code" => code, "resource" => resource } : code
      PluginStore.set(PLUGIN_NAME, ERROR, error)
      Rails.logger.warn(["VS localization repository synchronization", code, resource].compact.join(": "))
      { error: code, resource: resource }
    end

    def clear_error
      PluginStore.remove(PLUGIN_NAME, ERROR) if PluginStore.get(PLUGIN_NAME, ERROR)
    end
  end
end
