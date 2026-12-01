# frozen_string_literal: true

module ::DiscourseVsLocalization
  class Importer
    def self.run(project, user, upload)
      rows = ModArchive.new(project).read(upload)
      result = { added: 0, updated: 0, skipped: 0 }
      project.with_lock do
        rows.each_slice(250) do |batch|
          merge_batch(project, user, batch, result)
          # A reimport can recover the original spelling without changing a reviewed translation.
          prefixed = batch.filter_map { |row| row[:key] if row[:explicit_key_prefix] }
          if prefixed.any?
            project.entries.where(key: prefixed, explicit_key_prefix: false).update_all(explicit_key_prefix: true)
          end
        end
        project.import_state = "ready"
        project.updated_at = Time.current if result[:added] + result[:updated] > 0
        project.save!
      end
      result
    end

    def self.merge_batch(project, user, batch, result)
      existing = project.entries.where(key: batch.pluck(:key)).index_by(&:key)
      now = Time.current
      attributes = []
      revisions = {}
      batch.each do |row|
        entry = existing[row[:key]] || Entry.new(project: project, key: row[:key])
        previous = entry.persisted? ? entry.snapshot : {}
        entry.source = row[:source] if entry.source.blank? && row[:source].present?
        entry.target = row[:target] if entry.target.blank? && row[:target].present?
        if entry.persisted? && !entry.changed?
          result[:skipped] += 1
          next
        end
        entry.confirmed = false
        entry.version += 1 if entry.persisted?
        entry.validate!
        after = entry.snapshot
        attributes << after.merge(
          project_id: project.id,
          key: entry.key,
          version: entry.version,
          created_at: entry.created_at || now,
          updated_at: now
        )
        revisions[entry.key] = {
          user_id: user.id,
          version: entry.version,
          action: "import",
          before: previous,
          after: after,
          created_at: now
        }
        result[entry.new_record? ? :added : :updated] += 1
        next unless entry.included?
        project.total_count += 1 if entry.new_record?
        project.translated_count += 1 if previous["target"].blank? && entry.target.present?
        project.confirmed_count -= 1 if previous["confirmed"]
      end
      return if attributes.empty?
      # The project lock also serializes manual edits. Write all revisions with their actual entry IDs.
      saved =
        Entry.upsert_all(
          attributes,
          unique_by: %i[project_id key],
          update_only: %i[source target confirmed version updated_at],
          returning: %w[id key],
          record_timestamps: false
        )
      Revision.insert_all!(
        saved.map { |entry| revisions.fetch(entry["key"]).merge(entry_id: entry["id"]) }
      )
    end
    private_class_method :merge_batch
  end
end
