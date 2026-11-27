defmodule Sponte.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      SponteWeb.Telemetry,
      Sponte.Repo,
      {DNSCluster, query: Application.get_env(:sponte, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Sponte.PubSub},
      {Oban, oban_config()},
      Sponte.Throttle,
      # Start to serve requests, typically the last entry
      SponteWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Sponte.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    SponteWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  # The digest cron runs in the instance zone (task 040), a runtime
  # setting — so it goes into the Cron plugin here, not in config.exs.
  # Public for its test only.
  @doc false
  def oban_config do
    :sponte
    |> Application.fetch_env!(Oban)
    |> Keyword.update(:plugins, [], fn plugins ->
      Enum.map(plugins, fn
        {Oban.Plugins.Cron, opts} ->
          {Oban.Plugins.Cron, Keyword.put(opts, :timezone, Sponte.TimeZone.instance())}

        plugin ->
          plugin
      end)
    end)
  end
end
