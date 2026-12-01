# frozen_string_literal: true

require "octokit"
require "jwt"

module ::DiscourseVsLocalization
  class GithubFork
    UPSTREAM = "vscn-studio/VintageStory-Chinese-Language-Package"
    BASE = "main"
    NAME = /\A[A-Za-z0-9][A-Za-z0-9._-]{0,99}\z/
    LOGIN = /\A[A-Za-z0-9][A-Za-z0-9-]{0,38}\z/
    OPTIONS = { connection_options: { request: { open_timeout: 5, timeout: 20 } } }.freeze

    class Error < StandardError
      attr_reader :code
      def initialize(code)
        @code = code
        super(I18n.t("vsl.github_errors.#{code}"))
      end
    end

    attr_reader :client, :reader, :name

    def initialize(user)
      @user = user
      @account = UserAssociatedAccount.select(:provider_uid, :info).find_by(user_id: user.id, provider_name: "github")
    end

    def settings
      slug = SiteSetting.vslocalization_github_app_slug
      saved = PluginStore.get(PLUGIN_NAME, preference_key) if @account
      owner, repository = saved.to_s.split("/", 2)
      {
        login_enabled: SiteSetting.enable_github_logins,
        linked: @account.present?,
        owner: owner.presence || @account&.info&.dig("nickname"),
        repository: repository.presence || UPSTREAM.split("/").last,
        upstream: UPSTREAM,
        base: BASE,
        app_ready: configured?,
        install_url: ("https://github.com/apps/#{slug}/installations/new" if configured?)
      }
    end

    def connect!(owner, repository)
      raise Error, "login" unless SiteSetting.enable_github_logins && @account
      raise Error, "setup" unless configured?
      raise Error, "fork" unless LOGIN.match?(owner.to_s) && NAME.match?(repository.to_s)
      @name = "#{owner}/#{repository}"
      raise Error, "fork" if @name.casecmp?(UPSTREAM)

      app = self.class.app_client
      installation = app.find_repository_installation(@name)
      raise Error, "owner" unless installation.account.id.to_s == @account.provider_uid.to_s
      raise Error, "permission" unless installation.permissions.contents == "write"
      token = app.create_app_installation_access_token(
        installation.id, repositories: [repository], permissions: { contents: "write" }
      ).token
      @client = Octokit::Client.new(**OPTIONS, access_token: token)
      repo = @client.repository(@name)
      raise Error, "owner" unless repo.owner.id.to_s == @account.provider_uid.to_s && repo.owner.type == "User"
      unless repo.fork && repo.full_name.casecmp?(@name) && repo.source&.full_name.to_s.casecmp?(UPSTREAM)
        raise Error, "fork"
      end
      @name = repo.full_name
      # The site's login app can read public data even if the user's last login token has expired.
      @reader = Octokit::Client.new(
        **OPTIONS, client_id: SiteSetting.github_client_id.presence, client_secret: SiteSetting.github_client_secret.presence
      )
      self
    rescue OpenSSL::PKey::PKeyError, JWT::EncodeError
      raise Error, "setup"
    rescue Octokit::NotFound
      raise Error, "installation"
    end

    def remember!
      @user.with_lock { PluginStore.set(PLUGIN_NAME, preference_key, name) }
    end

    def self.app_client
      id = SiteSetting.vslocalization_github_app_id
      pem = SiteSetting.vslocalization_github_private_key
      raise Error, "setup" if id.blank? || pem.blank?
      now = Time.now.to_i
      key = OpenSSL::PKey::RSA.new(pem)
      jwt = JWT.encode({ iat: now - 60, exp: now + 540, iss: id }, key, "RS256")
      Octokit::Client.new(**OPTIONS, bearer_token: jwt)
    rescue OpenSSL::PKey::PKeyError, JWT::EncodeError
      raise Error, "setup"
    end

    private

    def preference_key
      "github-fork-#{@user.id}-#{@account&.provider_uid}"
    end

    def configured?
      SiteSetting.vslocalization_github_app_slug.present? &&
        SiteSetting.vslocalization_github_app_id.present? && SiteSetting.vslocalization_github_private_key.present?
    end
  end
end
