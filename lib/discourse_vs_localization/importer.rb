# frozen_string_literal: true

module ::DiscourseVsLocalization
  class Importer
    def self.run(project)
      return unless project.import_state == "pending"
      metadata, url = ModArchive.lookup(project.mod_id)
      rows =
        (
          if url
            ModArchive.download(url, 128.megabytes) do |f|
              ModArchive.read(f.path, project.source_language, project.target_language)
            end
          else
            []
          end
        )
      project.with_lock do
        return unless project.import_state == "pending"
        import_rows(project, rows)
        project.update!(metadata: metadata, import_state: rows.empty? ? "empty" : "ready")
      end
    rescue ModArchive::NotFound
      finish_failed_import(project, "not_found")
    rescue ModArchive::Unavailable,
           Compression::SafeZipReader::Error,
           Zip::Error,
           Zlib::Error,
           JSON::ParserError,
           OpenURI::HTTPError,
           IOError,
           SystemCallError,
           Timeout::Error,
           OpenSSL::SSL::SSLError,
           ArgumentError,
           EncodingError,
           ActiveRecord::RecordInvalid => e
      Rails.logger.warn("VS localization import failed for #{project.mod_id} (#{e.class})")
      finish_failed_import(project, "failed", metadata)
    end

    def self.finish_failed_import(project, state, metadata = nil)
      project.with_lock do
        return unless project.import_state == "pending"
        project.update!(metadata: metadata || project.metadata, import_state: state)
      end
    end

    def self.import_rows(project, rows)
      imported = 0
      translated = 0
      now = Time.current
      rows.each_slice(250) do |batch|
        attributes =
          batch.map do |row|
            entry = Entry.new(row.merge(project: project))
            entry.validate!
            row.merge(project_id: project.id, created_at: now, updated_at: now)
          end
        # A contributor can add keys while the archive is downloading.
        inserted =
          Entry.insert_all(
            attributes,
            unique_by: %i[project_id key],
            returning: %w[id source target]
          )
        revisions =
          inserted.map do |entry|
            translated += 1 if entry["target"].present?
            {
              entry_id: entry["id"],
              user_id: Discourse::SYSTEM_USER_ID,
              version: 1,
              action: "import",
              before: {
              },
              after: entry.slice("source", "target").merge("confirmed" => false),
              created_at: now
            }
          end
        Revision.insert_all!(revisions) if revisions.present?
        imported += revisions.size
      end
      project.total_count += imported
      project.translated_count += translated
    end
  end
end
