# frozen_string_literal: true

DiscourseVsLocalization::Engine.routes.draw do
  get "/" => "projects#page"
  get "/catalog" => "projects#index"
  scope "/contributors/:contributor_id", constraints: { contributor_id: /\d+/ } do
    get "/" => "contributors#show"
    get "/voters" => "contributors#voters"
    put "/vote" => "contributors#vote"
  end
  get "/ai-settings" => "ai_preferences#show"
  put "/ai-settings" => "ai_preferences#update"
  post "/ai-settings/test" => "ai_preferences#test"
  post "/projects" => "projects#create"
  get "/versions" => "projects#versions"
  get "/:project_id" => "projects#page", :constraints => { project_id: /\d+/ }
  scope "/:project_id", constraints: { project_id: /\d+/ } do
    get "/entries" => "projects#workspace"
    put "/version" => "projects#confirm_version"
    get "/github-pr" => "github_prs#show"
    post "/github-pr/verify" => "github_prs#verify"
    post "/github-pr/preview" => "github_prs#preview"
    post "/github-pr/publish" => "github_prs#publish"
    get "/repository-sync" => "repository_syncs#show"
    put "/repository-sync" => "repository_syncs#configure"
    delete "/repository-sync" => "repository_syncs#configure"
    post "/repository-sync/resolve" => "repository_syncs#resolve"
    post "/repository-sync/push" => "repository_syncs#push"
    get "/ai-batch" => "projects#ai_batch"
    post "/ai-batch" => "projects#start_ai_batch"
    post "/ai-batch/recover" => "projects#recover_ai_batch"
    post "/ai-batch/stop" => "projects#stop_ai_batch"
    post "/import" => "projects#import"
    delete "/" => "projects#destroy"
    post "/entries" => "entries#create"
    put "/entries/bulk" => "entries#bulk"
    get "/entries/added" => "entries#added"
    scope "/entries/:entry_id", constraints: { entry_id: /\d+/ } do
      put "/" => "entries#update"
      put "/inclusion" => "entries#inclusion"
      get "/history" => "entries#history"
      post "/restore" => "entries#restore"
      post "/suggest" => "entries#suggest"
    end
  end
end

Discourse::Application.routes.draw { mount ::DiscourseVsLocalization::Engine, at: "/l10n" }
