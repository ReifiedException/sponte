defmodule Sponte.Repo do
  use Ecto.Repo,
    otp_app: :sponte,
    adapter: Ecto.Adapters.Postgres
end
