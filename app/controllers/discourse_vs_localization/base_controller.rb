# frozen_string_literal: true

module ::DiscourseVsLocalization
  class BaseController < ::ApplicationController
    requires_plugin PLUGIN_NAME

    private

    def project
      @project ||= Project.find(params[:project_id])
    end

    def ensure_editor
      ensure_logged_in
      raise Discourse::InvalidAccess unless Project.editable_by?(current_user)
    end

    def paginate(relation, total: nil)
      per_page = 25
      total ||= relation.count
      pages = [(total + per_page - 1) / per_page, 1].max
      page = params[:page].to_i.clamp(1, pages)
      {
        page: page,
        pages: pages,
        total_results: total,
        items: relation.limit(per_page).offset((page - 1) * per_page).map { |item| yield item }
      }
    end

    def pattern(value)
      "%#{ActiveRecord::Base.sanitize_sql_like(value.to_s.strip.first(200))}%"
    end
  end
end
