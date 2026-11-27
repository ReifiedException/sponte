defmodule SponteWeb.Router do
  use SponteWeb, :router

  import SponteWeb.UserAuth

  # Content-Security-Policy (task 031). One literal string so that
  # Sobelow can read it; no 'unsafe-inline' / 'unsafe-eval' anywhere.
  # - script-src: the sha256 hash is that of the exact bytes of the
  #   inline theme script in layouts/root.html.heex. Editing the script
  #   changes the hash; SponteWeb.ContentSecurityPolicyTest fails until
  #   the hash here is updated.
  # - img-src data:: heroicons are data: URIs in CSS masks.
  @browser_headers %{
    "content-security-policy" =>
      "default-src 'self'; script-src 'self' 'sha256-BK52NP1e8rQFFVZCoDYB4YoCL0cZc/KAVl4dkMM7/QM='; style-src 'self'; font-src 'self'; img-src 'self' data:; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'"
  }

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {SponteWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers, @browser_headers
    plug :fetch_current_scope_for_user
    plug SponteWeb.Locale
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  # Deploy verification (policy §3.5): no session, no CSRF, no auth.
  scope "/", SponteWeb do
    pipe_through :api

    get "/version", VersionController, :show
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:sponte, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    # Dev-only tools render inline <script>/<style> (and the dashboard
    # a data: font), so they get their own, weaker policy instead of
    # loosening @browser_headers (task 031, Igor's decision: variant c).
    # frame-ancestors 'self': the mailbox shows HTML emails in an iframe
    # of /dev/mailbox/:id/html.
    # Never compiled outside dev_routes.
    @dev_tools_headers %{
      "content-security-policy" =>
        "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; font-src 'self' data:; img-src 'self' data:; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'self'"
    }

    pipeline :dev_tools do
      plug :accepts, ["html"]
      plug :fetch_session
      plug :fetch_live_flash
      plug :protect_from_forgery
      plug :put_secure_browser_headers, @dev_tools_headers
    end

    scope "/dev" do
      pipe_through :dev_tools

      live_dashboard "/dashboard", metrics: SponteWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  ## Authentication routes

  scope "/", SponteWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :require_authenticated_user,
      on_mount: [
        {SponteWeb.UserAuth, :require_authenticated},
        SponteWeb.Locale,
        SponteWeb.TimeZone
      ] do
      live "/", BoardLive
      live "/overview", OverviewLive, :list
      live "/overview/graph", OverviewLive, :graph
      live "/tasks/:id", TaskLive
      live "/circles", CirclesLive
      live "/circles/:id", CircleLive
      live "/users/settings", UserLive.Settings, :edit
      live "/users/settings/confirm-email/:token", UserLive.Settings, :confirm_email
    end

    # File downloads inherit the task's visibility; every failure is
    # the same 404 (task 021, docs/attachments.md).
    get "/tasks/:task_id/files/:id", FileController, :show

    post "/users/update-password", UserSessionController, :update_password
  end

  scope "/", SponteWeb do
    pipe_through [:browser]

    live_session :current_user,
      on_mount: [{SponteWeb.UserAuth, :mount_current_scope}, SponteWeb.Locale] do
      live "/users/register", UserLive.Registration, :new
      live "/users/log-in", UserLive.Login, :new
      live "/users/log-in/:token", UserLive.Confirmation, :new
    end

    post "/users/log-in", UserSessionController, :create
    delete "/users/log-out", UserSessionController, :delete
  end
end
