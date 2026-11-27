import Config

# Only in tests, remove the complexity from the password hashing algorithm
config :bcrypt_elixir, :log_rounds, 1

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :sponte, Sponte.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "sponte_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :sponte, SponteWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "z30/8qs9Zbb+czgPTSTdky1FJJGVimGKdjeghw8xJQH7f8g4cDeQtWmgm+u3V+Cz",
  server: false

# Oban never runs jobs on its own in tests; they are executed
# explicitly (Oban.Testing / direct calls).
config :sponte, Oban, testing: :manual

# In test we don't send emails; they are still rendered as SMTP would
# render them, so an address Swoosh cannot encode fails here too (task 038)
config :sponte, Sponte.Mailer, adapter: Sponte.RenderingMailAdapter

# Blob storage under tmp/, apart from the dev root; keys are UUIDs, so
# runs never collide and leftovers are harmless
config :sponte, :storage, adapter: Sponte.Storage.Local, root: "tmp/storage/test"

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true
