# frozen_string_literal: true

module ::DiscourseVsLocalization
  class Entry < ActiveRecord::Base
    self.table_name = "vsl_entries"
    belongs_to :project
    has_many :revisions

    MAX_TEXT = 65_535
    validates :key, presence: true, length: { maximum: 512 }, format: { without: /[[:cntrl:]]/ }
    validates :source, :target, length: { maximum: MAX_TEXT }, format: { without: /\x00/ }
    validate do
      errors.add(:base, I18n.t("vsl.empty_entry")) if source.blank? && target.blank?
      errors.add(:base, I18n.t("vsl.empty_confirmation")) if confirmed && target.blank?
    end

    def snapshot
      slice(:source, :target, :confirmed)
    end

    def needs_translation?
      !confirmed? && target.blank? && source.present?
    end

    def payload
      slice(:id, :key, :version).merge(snapshot)
    end
  end
end
