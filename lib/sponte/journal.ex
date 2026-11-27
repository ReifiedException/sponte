defmodule Sponte.Journal do
  @moduledoc """
  The event journal — the single source of truth.

  The only write paths are `append/5` and `append_many/4` (`append/5`
  is a one-event `append_many/4`). One transaction: advisory lock,
  events, projections. The lock serializes writes, so `event_id` order
  matches visibility order — the `events_after/2` cursor cannot lose
  events under concurrent commits. This is a deliberate cost: globally
  sequential writes, negligible at small-team volumes.

  Cursor-based reading is the public contract (see docs/journal-schema.md).
  PubSub is only a "something new" signal for live subscribers, not a
  delivery mechanism: a consumer that misses the signal catches up from
  its cursor.

  Reading has two kinds of consumers, and the signatures keep them
  apart (docs/visibility.md, "Следствия для чтения и API журнала"):

    * **system consumers** — parts of the server itself, such as the
      notification router. They read the whole journal; scoping their
      output is delivery's job, which is personal by construction.
      `events_after/2`, `events_recorded_after/2` and `task_events/1`
      are their reads and stay scope-free.
    * **viewer consumers** — a person's eyes: the task page's history
      goes through `Sponte.Board.task_history/2` with the viewer's
      `%Scope{}`, and integrations acting on a person's behalf read
      `events_after/3` with the person's scope — only events of tasks
      visible to that person (`Sponte.Board.Visibility`). The contract
      nuance: the cursor position stays global, so "read up to N" does
      not mean "saw everything up to N" — when a person's visibility
      grows, the past appears under their cursor, and the client
      resyncs the task via its full history
      (`Sponte.Board.task_history/2`). A scoped
      `events_recorded_after(scope, task_ids, since)` stays reserved
      until a viewer consumer needs it.
  """

  import Ecto.Query

  alias Sponte.Accounts.Scope
  alias Sponte.Board.Visibility
  alias Sponte.Journal.{Event, Projector}
  alias Sponte.Repo

  @journal_lock_key 0x53504F4E5445
  @pubsub_topic "journal"

  @type actor :: %{actor_id: Ecto.UUID.t(), actor_kind: String.t()}

  @doc "Identifier for a new task or invitation (UUIDv7)."
  def new_id, do: UUIDv7.generate()

  def pubsub_topic, do: @pubsub_topic

  @doc """
  Appends an event and updates projections atomically.

  `expected_version` is the task version the author acted upon;
  for `task_created` it is 0. A concurrent write with the same version
  returns `{:error, :version_conflict}` — the author re-reads and retries.

  Returns `{:ok, event}` or `{:error, reason}` where reason is one of:
  `:version_conflict`, `:task_not_found`, `:not_a_participant`,
  `:invitation_not_found`, `:blocked_by_hard_link`, `:hard_link_cycle`,
  or an `%Ecto.Changeset{}` for an invalid event.
  """
  def append(%{actor_id: _, actor_kind: _} = actor, task_id, expected_version, type, payload)
      when is_binary(type) and is_map(payload) do
    with {:ok, [event]} <- append_many(actor, task_id, expected_version, [{type, payload}]) do
      {:ok, event}
    end
  end

  @doc """
  Appends several events of one task atomically: sequential versions
  starting at `expected_version + 1`, one transaction, one advisory
  lock, one PubSub signal. A composite operation either fully happens
  or not at all — an accepted invitation cannot exist without the
  matching join.

  `events` is a non-empty list of `{type, payload}` tuples appended in
  order. Returns `{:ok, events}` in the same order, or `{:error, reason}`
  with the same reasons as `append/5`.

  Option `:precondition` — a zero-arity function run inside the
  transaction, after the lock and before the events: `:ok` lets the
  append proceed, `{:error, reason}` rolls it back with that reason. It
  is for a command-level rule that must see the serialized state — the
  file quota (task 039): two concurrent attachments cannot both pass it.
  Unlike the projector's invariants it belongs to the command, not to
  the event, and is never part of a replay.
  """
  def append_many(actor, task_id, expected_version, events, opts \\ [])

  def append_many(%{actor_id: _, actor_kind: _} = actor, task_id, expected_version, events, opts)
      when is_list(events) and events != [] and is_list(opts) do
    precondition = Keyword.get(opts, :precondition, fn -> :ok end)

    result =
      Repo.transaction(fn ->
        Repo.query!("SELECT pg_advisory_xact_lock($1)", [@journal_lock_key])

        with {:error, reason} <- precondition.() do
          Repo.rollback(reason)
        end

        events
        |> Enum.with_index(expected_version + 1)
        |> Enum.map(fn {{type, payload}, version} ->
          insert_and_project!(actor, task_id, version, type, payload)
        end)
      end)

    with {:ok, appended} <- result do
      # Signal after commit, outside the transaction (no I/O inside it).
      Phoenix.PubSub.broadcast(Sponte.PubSub, @pubsub_topic, {:journal, :appended})
      {:ok, appended}
    end
  end

  defp insert_and_project!(actor, task_id, version, type, payload)
       when is_binary(type) and is_map(payload) do
    attrs = %{
      task_id: task_id,
      version: version,
      actor_id: actor.actor_id,
      actor_kind: actor.actor_kind,
      occurred_at: Map.get(payload, :occurred_at) || DateTime.utc_now(),
      type: type,
      payload: stringify_keys(Map.delete(payload, :occurred_at))
    }

    case Repo.insert(Event.changeset(attrs)) do
      {:ok, event} ->
        :ok = Projector.apply_event(event)
        event

      {:error, changeset} ->
        if version_conflict?(changeset) do
          Repo.rollback(:version_conflict)
        else
          Repo.rollback(changeset)
        end
    end
  end

  @doc """
  Events with `event_id > cursor`, ascending. Public contract: the
  consumer keeps its own position and catches up after downtime.

  A system consumer's read — it sees the whole journal. The viewer
  variant is `events_after/3`.
  """
  def events_after(cursor, limit \\ 100) when is_integer(cursor) do
    from(e in Event, where: e.event_id > ^cursor, order_by: e.event_id, limit: ^limit)
    |> Repo.all()
  end

  @doc """
  The viewer variant of `events_after/2`: only events of tasks visible
  to the scope's user (`Sponte.Board.Visibility`). The cursor is still
  global — see the moduledoc for what that means to a client whose
  visibility grows.
  """
  def events_after(%Scope{} = scope, cursor, limit) when is_integer(cursor) do
    from(e in Event,
      where:
        e.event_id > ^cursor and
          e.task_id in subquery(Visibility.visible_task_ids(scope)),
      order_by: e.event_id,
      limit: ^limit
    )
    |> Repo.all()
  end

  @doc """
  Events of one task in version order. A system consumer's read (the
  notification router derives recipients from it); the task page's
  history goes through `Sponte.Board.task_history/2` with the viewer's
  scope instead.
  """
  def task_events(task_id) do
    from(e in Event, where: e.task_id == ^task_id, order_by: e.version)
    |> Repo.all()
  end

  @doc """
  Events of the given tasks recorded after `since`, in journal order —
  the daily digest reads one day at a time. `recorded_at` (not
  `occurred_at`): the digest reports what reached the journal since
  yesterday, so a backdated event still gets told once.

  A system consumer's read — it sees the whole journal. A scoped
  viewer variant stays reserved (see the moduledoc).
  """
  def events_recorded_after(task_ids, %DateTime{} = since) when is_list(task_ids) do
    from(e in Event,
      where: e.task_id in ^task_ids and e.recorded_at > ^since,
      order_by: e.event_id
    )
    |> Repo.all()
  end

  @doc "Current task version; 0 when there are no events."
  def current_version(task_id) do
    from(e in Event, where: e.task_id == ^task_id, select: max(e.version))
    |> Repo.one() || 0
  end

  defp version_conflict?(changeset) do
    Enum.any?(changeset.errors, fn
      {:version, {_, opts}} -> opts[:constraint] == :unique
      _ -> false
    end)
  end

  # Payloads are normalized to string keys on the way in: JSONB comes back
  # from the database with string keys, and the projector must see a single
  # shape in both cases. Atomizing external keys is forbidden by policy.
  defp stringify_keys(map) do
    Map.new(map, fn
      {k, v} when is_map(v) and not is_struct(v) -> {to_string(k), stringify_keys(v)}
      {k, v} -> {to_string(k), v}
    end)
  end
end
