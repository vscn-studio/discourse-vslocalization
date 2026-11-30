# frozen_string_literal: true

class CreateVslContributorVotes < ActiveRecord::Migration[7.2]
  def change
    create_table :vsl_contributor_votes do |t|
      t.references :contributor,
                   null: false,
                   index: false,
                   foreign_key: {
                     to_table: :users,
                     on_delete: :cascade
                   }
      t.references :voter, null: false, foreign_key: { to_table: :users, on_delete: :cascade }
      t.integer :value, limit: 2, null: false
      t.timestamps
      t.index %i[contributor_id voter_id], unique: true
      t.check_constraint "value IN (-1, 1) AND contributor_id <> voter_id",
                         name: "vsl_valid_contributor_vote"
    end
  end
end
