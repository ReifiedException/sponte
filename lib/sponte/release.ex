defmodule Sponte.Release do
  @moduledoc """
  Tasks invoked from the release binary (`bin/sponte eval ...`) by the
  deploy script — a release ships no Mix, so anything the deploy needs
  lives here. Each task starts the repo for itself via
  `Ecto.Migrator.with_repo/2` and is safe to run while the service is
  down.
  """

  alias Sponte.Journal.Event
  alias Sponte.Notifications
  alias Sponte.Notifications.Cursor

  @app :sponte

  @doc """
  A boot probe for a freshly built artifact: loads the application,
  starts the repo and touches the database. Runs before anything
  destructive, so a broken artifact aborts the deploy without having
  changed a thing (policy §9.1).
  """
  def boot_check do
    with_repo(fn repo ->
      %{rows: [[1]]} = repo.query!("SELECT 1")
      IO.puts("boot-check: ok")
    end)
  end

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end

    :ok
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  @doc """
  First-enablement guard for the notifications consumer (follow-up #9):
  a cursor that does not exist yet starts at the journal's current tail,
  so the first delivery run does not replay the whole history as email.
  A no-op when the cursor row already exists.
  """
  def init_notification_cursor do
    with_repo(fn repo ->
      name = Notifications.consumer()

      case repo.get(Cursor, name) do
        nil ->
          tail = repo.aggregate(Event, :max, :event_id) || 0
          repo.insert!(%Cursor{name: name, cursor: tail}, on_conflict: :nothing)
          IO.puts("notification cursor: initialized at #{tail}")

        %Cursor{cursor: cursor} ->
          IO.puts("notification cursor: exists at #{cursor} — skipped")
      end
    end)
  end

  @doc """
  Seeds the demo data (task 009) around the owner account given by
  `SEED_OWNER_EMAIL` (e.g. owner@example.com; there is no default).
  Refusal — the variable unset, an unknown owner or an already-seeded
  database — raises, so `bin/sponte eval` exits non-zero.
  """
  def seed_demo do
    owner_email =
      case System.get_env("SEED_OWNER_EMAIL") do
        email when email in [nil, ""] ->
          raise "demo seed refused: SEED_OWNER_EMAIL is not set — " <>
                  "give the address of a registered owner"

        email ->
          email
      end

    with_repo(fn _repo ->
      # `bin/sponte eval` starts no application tree, but the journal
      # broadcasts an after-commit signal — give it a PubSub to talk to.
      {:ok, _} = Application.ensure_all_started(:phoenix_pubsub)

      {:ok, _} =
        Supervisor.start_link([{Phoenix.PubSub, name: Sponte.PubSub}], strategy: :one_for_one)

      case Sponte.DemoSeed.run(owner_email) do
        {:ok, summary} ->
          IO.puts(
            "demo seed: #{summary.people} people, #{summary.tasks} tasks, " <>
              "#{summary.events} events around #{owner_email}"
          )

          IO.puts(
            "demo seed: re-running is refused by design; " <>
              "to start over, wipe the database wholesale"
          )

        {:error, reason} ->
          raise "demo seed refused: #{inspect(reason)}"
      end
    end)
  end

  defp with_repo(fun) do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, fun)
    end

    :ok
  end

  defp repos, do: Application.fetch_env!(@app, :ecto_repos)

  defp load_app do
    Application.ensure_loaded(@app)
  end
end
