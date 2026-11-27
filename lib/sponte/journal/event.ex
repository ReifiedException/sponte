defmodule Sponte.Journal.Event do
  @moduledoc """
  A journal event. The journal is append-only and is the single source
  of truth; rows in this table are never modified (database trigger).

  `event_id` is the public cursor of the journal API. Id order matches
  visibility order only because writes are serialized by an advisory
  lock (see `Sponte.Journal.append/5`).
  """

  use Ecto.Schema

  import Ecto.Changeset

  @event_types ~w(
    task_created title_changed description_changed
    participation_joined participation_left role_changed
    invited invite_accepted invite_declined invite_redirected
    waiting waiting_resolved
    noted_time time_corrected
    commented content_revised content_redacted
    scope_extended
    linked unlinked
    completed reopened
    archived
    estimated
    file_attached file_removed
    circle_entry
  )

  @actor_kinds ~w(user integration)

  @primary_key {:event_id, :id, autogenerate: true}
  schema "events" do
    field :task_id, Ecto.UUID
    field :version, :integer
    field :actor_id, Ecto.UUID
    field :actor_kind, :string
    field :occurred_at, :utc_datetime_usec
    field :recorded_at, :utc_datetime_usec, read_after_writes: true
    field :type, :string
    field :payload, :map, default: %{}
  end

  def event_types, do: @event_types

  def changeset(attrs) do
    %__MODULE__{}
    |> cast(attrs, [:task_id, :version, :actor_id, :actor_kind, :occurred_at, :type, :payload])
    |> validate_required([:task_id, :version, :actor_id, :actor_kind, :occurred_at, :type])
    |> validate_inclusion(:type, @event_types)
    |> validate_inclusion(:actor_kind, @actor_kinds)
    |> validate_number(:version, greater_than: 0)
    |> validate_payload()
    |> unique_constraint([:task_id, :version], error_key: :version)
  end

  # Minimal checks for payload keys that semantics makes mandatory.
  # Full shape validation belongs to the command layer; here we enforce
  # only what the fixed semantic decisions require.
  defp validate_payload(changeset) do
    type = get_field(changeset, :type)
    payload = get_field(changeset, :payload) || %{}

    validate_payload_for(type, changeset, payload)
  end

  # Decision #3: a reopening reason is mandatory
  defp validate_payload_for("reopened", changeset, payload),
    do: require_payload_key(changeset, payload, "reason")

  defp validate_payload_for("task_created", changeset, payload),
    do: require_payload_key(changeset, payload, "title")

  defp validate_payload_for("invited", changeset, payload) do
    changeset
    |> require_payload_key(payload, "invitation_id")
    |> require_payload_key(payload, "invitee_id")
  end

  defp validate_payload_for("waiting", changeset, payload),
    do: require_payload_key(changeset, payload, "description")

  defp validate_payload_for("linked", changeset, payload) do
    changeset
    |> require_payload_key(payload, "other_task_id")
    |> require_payload_key(payload, "kind")
    |> require_payload_key(payload, "direction")
  end

  defp validate_payload_for("unlinked", changeset, payload),
    do: require_payload_key(changeset, payload, "other_task_id")

  defp validate_payload_for("file_attached", changeset, payload) do
    changeset
    |> require_payload_key(payload, "attachment_id")
    |> require_payload_key(payload, "filename")
    |> require_payload_key(payload, "storage_key")
  end

  defp validate_payload_for("file_removed", changeset, payload),
    do: require_payload_key(changeset, payload, "attachment_id")

  # 024: the reasoned entry records its reason and its grounds —
  # every circle that gave the right at the moment of the act. Only
  # ids: circle names must not be copied into the task journal, or
  # an invisible circle would stop being indistinguishable from a
  # missing one.
  defp validate_payload_for("circle_entry", changeset, payload) do
    changeset
    |> require_payload_key(payload, "reason")
    |> require_circle_ids(payload)
  end

  # 017: the key must be present — an explicit null is the honest
  # "I no longer know", so its value is deliberately unchecked.
  defp validate_payload_for("estimated", changeset, payload) do
    if Map.has_key?(payload, "date") do
      changeset
    else
      add_error(changeset, :payload, "missing required key date")
    end
  end

  defp validate_payload_for(_type, changeset, _payload), do: changeset

  defp require_circle_ids(changeset, payload) do
    case payload["circle_ids"] do
      [_ | _] -> changeset
      _ -> add_error(changeset, :payload, "missing required key circle_ids")
    end
  end

  defp require_payload_key(changeset, payload, key) do
    case payload[key] do
      value when value in [nil, ""] ->
        add_error(changeset, :payload, "missing required key #{key}")

      _ ->
        changeset
    end
  end
end
