# frozen_string_literal: true

module ::DiscourseVsLocalization
  class Revision < ActiveRecord::Base
    self.table_name = "vsl_revisions"
    belongs_to :entry
    belongs_to :user, optional: true

    def payload
      slice(:version, :action, :before, :after, :created_at).merge(username: user&.username)
    end
  end
end
