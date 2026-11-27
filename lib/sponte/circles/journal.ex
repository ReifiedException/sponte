defmodule Sponte.Circles.Journal do
  @moduledoc """
  The circles journal — the source of truth for circles, a separate
  table (`circle_events`) under the events discipline: append-only
  (database trigger), this module's `append/5` is the only write path,
  optimistic concurrency by `(circle_id, version)`, projections updated
  in the same transaction (`Sponte.Circles.Projector`).

  Deliberate differences from the task journal (`Sponte.Journal`):

    * **no advisory lock is taken** and **`event_id` is NOT a public
      cursor**: the circles journal has no API contract, so nothing
      requires id order to match visibility order under concurrent
      commits. If a circles API ever appears, revisit this decision —
      a cursor contract needs the lock.
    * circle events never enter the task journal, its API
      (`Sponte.Journal.events_after/2,3`) or the task notification
      routing — the public journal contract does not change.

  Consumers that must not lose events (the notification sender) read
  the projections or a `recorded_at` window, never an id cursor.

  PubSub carries only a "something new" signal for live pages, not a
  delivery mechanism — same rule as the task journal.
  """

  import Ecto.Query

  alias Sponte.Circles.{Event, Projector}
  alias Sponte.Repo

  @pubsub_topic "circles"

  @type actor :: %{actor_id: Ecto.UUID.t(), actor_kind: String.t()}

  @doc "Identifier for a new circle or circle invitation (UUIDv7)."
  def new_id, do: UUIDv7.generate()

  def pubsub_topic, do: @pubsub_topic

  @doc """
  Appends one circle event and updates projections atomically.

  `expected_version` is the circle version the author acted upon;
  for `circle_created` it is 0. A concurrent write with the same
  version returns `{:error, :version_conflict}` — the author re-reads
  and retries.

  Returns `{:ok, event}` or `{:error, reason}` where reason is one of
  `:version_conflict`, `:circle_not_found`, `:invitation_not_found`,
  or an `%Ecto.Changeset{}` for an invalid event.
  """
  def append(%{actor_id: _, actor_kind: _} = actor, circle_id, expected_version, type, payload)
      when is_binary(type) and is_map(payload) do
    attrs = %{
      circle_id: circle_id,
      version: expected_version + 1,
      actor_id: actor.actor_id,
      actor_kind: actor.actor_kind,
      occurred_at: Map.get(payload, :occurred_at) || DateTime.utc_now(),
      type: type,
      payload: stringify_keys(Map.delete(payload, :occurred_at))
    }

    result =
      Repo.transaction(fn ->
        case Repo.insert(Event.changeset(attrs)) do
          {:ok, event} ->
            :ok = Projector.apply_event(event)
            event

          {:error, changeset} ->
            rollback_failed_insert(changeset)
        end
      end)

    with {:ok, event} <- result do
      # Signal after commit, outside the transaction (no I/O inside it).
      Phoenix.PubSub.broadcast(Sponte.PubSub, @pubsub_topic, {:circles, :appended})
      {:ok, event}
    end
  end

  @doc "Events of one circle in version order."
  def circle_events(circle_id) do
    from(e in Event, where: e.circle_id == ^circle_id, order_by: e.version)
    |> Repo.all()
  end

  @doc """
  Events of the given circles recorded after `since`, in id order —
  the daily digest reads one day at a time. A `recorded_at` window,
  not an id cursor: `event_id` promises no cursor semantics here (see
  the moduledoc).
  """
  def events_recorded_after(circle_ids, %DateTime{} = since) when is_list(circle_ids) do
    from(e in Event,
      where: e.circle_id in ^circle_ids and e.recorded_at > ^since,
      order_by: e.event_id
    )
    |> Repo.all()
  end

  @doc "Current circle version; 0 when there are no events."
  def current_version(circle_id) do
    from(e in Event, where: e.circle_id == ^circle_id, select: max(e.version))
    |> Repo.one() || 0
  end

  defp rollback_failed_insert(changeset) do
    if version_conflict?(changeset) do
      Repo.rollback(:version_conflict)
    else
      Repo.rollback(changeset)
    end
  end

  defp version_conflict?(changeset) do
    Enum.any?(changeset.errors, fn
      {:version, {_, opts}} -> opts[:constraint] == :unique
      _ -> false
    end)
  end

  # Same normalization as the task journal: string keys on the way in,
  # so the projector sees one shape whether the payload comes from code
  # or back from JSONB.
  defp stringify_keys(map) do
    Map.new(map, fn
      {k, v} when is_map(v) and not is_struct(v) -> {to_string(k), stringify_keys(v)}
      {k, v} -> {to_string(k), v}
    end)
  end
end
