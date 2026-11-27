# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :sponte, :scopes,
  user: [
    default: true,
    module: Sponte.Accounts.Scope,
    assign_key: :current_scope,
    access_path: [:user, :id],
    schema_key: :user_id,
    schema_type: :binary_id,
    schema_table: :users,
    test_data_fixture: Sponte.AccountsFixtures,
    test_setup_helper: :register_and_log_in_user
  ]

config :sponte,
  ecto_repos: [Sponte.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configure the endpoint
config :sponte, SponteWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: SponteWeb.ErrorHTML, json: SponteWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Sponte.PubSub,
  live_view: [signing_salt: "ieds1qYS"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Time zones (task 040). Dates shown to a person follow their browser's
# zone; the instance zone covers what has no browser — emails, the daily
# digest cron, the first render. INSTANCE_TIME_ZONE overrides it in
# config/runtime.exs; no other zone name lives in the code.
config :elixir, :time_zone_database, Tz.TimeZoneDatabase
config :sponte, :instance_time_zone, "Etc/UTC"

# Background jobs. The `notifications` queue has concurrency 1: the
# journal consumer must never run twice at once, or immediate emails
# could go out twice for the same events.
config :sponte, Oban,
  repo: Sponte.Repo,
  queues: [notifications: 1],
  plugins: [
    {Oban.Plugins.Pruner, max_age: 60 * 60 * 24 * 7},
    # The cron's timezone is the instance zone, put in at start by
    # Sponte.Application (it is a runtime setting).
    {Oban.Plugins.Cron,
     crontab: [
       {"* * * * *", Sponte.Notifications.ImmediateWorker},
       {"0 8 * * *", Sponte.Notifications.DigestWorker}
     ]}
  ]

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :sponte, Sponte.Mailer, adapter: Swoosh.Adapters.Local

# The sender of every outgoing email. The default is a placeholder that
# names no real domain; a deployment sets its own address via MAIL_FROM
# in runtime.exs (follow-up #9 — no hardcoded from-addresses).
config :sponte, :mail_from, {"Sponte", "sponte@localhost"}

# Blob storage for task files (task 021, docs/attachments.md). The
# dev default lives under tmp/ in the project; prod overrides the root
# in runtime.exs (STORAGE_ROOT, outside the release).
config :sponte, :storage, adapter: Sponte.Storage.Local, root: "tmp/storage/dev"

# Who may register (task 013). `:open` means no restriction — the
# dev/test default; prod always overrides this in runtime.exs from
# ALLOWED_EMAILS / ALLOWED_EMAIL_DOMAIN, where an empty configuration
# closes registration entirely.
config :sponte, :allowed_registrations, :open

# Sign-in throttling (task 034): {count, minutes} per fixed window.
# Failed password sign-ins and emails to an address (sign-in link,
# registration), each counted by email address and by client address.
# The instance owner overrides them in the environment — see
# config/runtime.exs and infra/sponte.env.example.
# File limits (task 039), in megabytes: the largest file, and the space
# one person's attached files may take across all tasks. The instance
# owner overrides them in the environment — config/runtime.exs.
config :sponte, Sponte.FileLimits,
  max_file_size_mb: 10,
  user_quota_mb: 250

config :sponte, Sponte.Throttle,
  password_email: {5, 15},
  password_client: {20, 15},
  mail_email: {3, 15},
  mail_client: {30, 60}

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  sponte: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.0",
  sponte: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
