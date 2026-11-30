# frozen_string_literal: true

module ::DiscourseVsLocalization
  class ContributorVote < ActiveRecord::Base
    self.table_name = "vsl_contributor_votes"
    belongs_to :contributor, class_name: "User"
    belongs_to :voter, class_name: "User"

    def self.allowed?(contributor, voter)
      Project.editable_by?(voter) && voter.id != contributor.id
    end

    def self.summary(contributor, viewer)
      votes = where(contributor_id: contributor.id)
      totals = votes.group(:value).count
      up = totals.fetch(1, 0)
      down = totals.fetch(-1, 0)
      {
        score: up - down,
        up: up,
        down: down,
        mine: (viewer && votes.where(voter_id: viewer.id).pick(:value)) || 0,
        can_vote: allowed?(contributor, viewer)
      }
    end
  end
end
