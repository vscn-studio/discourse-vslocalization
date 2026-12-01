# frozen_string_literal: true

module ::DiscourseVsLocalization
  class Entry < ActiveRecord::Base
    self.table_name = "vsl_entries"
    belongs_to :project
    has_many :revisions
    has_one :creation_revision, -> { where(version: 1, action: "create") }, class_name: "DiscourseVsLocalization::Revision"
    scope :included, -> { where(included: true) }

    MAX_TEXT = 65_535
    # Some original keys are whole tooltip lines, including their line ending.
    validates :key, presence: true, length: { maximum: 512 }, format: { without: /[[:cntrl:]&&[^\t\r\n]]/ }
    validates :source, :target, length: { maximum: MAX_TEXT }, format: { without: /\x00/ }
    validate do
      errors.add(:base, I18n.t("vsl.empty_entry")) if source.blank? && target.blank?
      errors.add(:base, I18n.t("vsl.empty_confirmation")) if confirmed && target.blank?
    end

    def snapshot
      slice(:source, :target, :confirmed)
    end

    def needs_translation?
      included? && !confirmed? && target.blank? && source.present?
    end

    def payload
      slice(:id, :key, :version, :included).merge(snapshot)
    end

    # Callers hold the project lock and save counters in the same transaction.
    def self.write_with_revisions!(attributes, revisions, update_only:)
      return if attributes.empty?
      saved = upsert_all(
        attributes, unique_by: %i[project_id key], update_only: update_only,
        returning: %w[id key], record_timestamps: false
      )
      Revision.insert_all!(saved.map { |row| revisions.fetch(row["key"]).merge(entry_id: row["id"]) })
    end
  end
end
