# frozen_string_literal: true

require "digest"

module ::DiscourseVsLocalization
  class AiSuggestionUse < ActiveRecord::Base
    self.table_name = "vsl_ai_suggestion_uses"
    belongs_to :entry
    belongs_to :user
    belongs_to :revision, optional: true

    def self.record!(entry, user, target, suggestion)
      create!(
        entry: entry,
        user: user,
        proofreading: target.present?,
        target_digest: Digest::SHA256.hexdigest(suggestion)
      )
    end

    def origin_for(target)
      Digest::SHA256.hexdigest(target) == target_digest ? "suggestion" : "revised_suggestion"
    end
  end
end
