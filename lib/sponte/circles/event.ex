defmodule Sponte.Circles.Event do
  @moduledoc """
  A circles journal event. The `circle_events` table is append-only
  (database trigger) and rows are never modified — the same discipline
  as `Sponte.Journal.Event`, in a separate table: circle events never
  enter the task journal or its public API.

  Unlike the task journal, `event_id` here is NOT a public cursor:
  the circles journal has no API contract, so no advisory lock
  serializes writes and id order is not promised to match visibility
  order (see `Sponte.Circles.Journal`).
  """

  use Ecto.Schema

  import Ecto.Changeset

  @event_types ~w(
    circle_created
    circle_invited circle_invitation_accepted circle_invitation_declined
    circle_left
  )

  @actor_kinds ~w(user integration)

  @primary_key {:event_id, :id, autogenerate: true}
  schema "circle_events" do
    field :circle_id, Ecto.UUID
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
    |> cast(attrs, [:circle_id, :version, :actor_id, :actor_kind, :occurred_at, :type, :payload])
    |> validate_required([:circle_id, :version, :actor_id, :actor_kind, :occurred_at, :type])
    |> validate_inclusion(:type, @event_types)
    |> validate_inclusion(:actor_kind, @actor_kinds)
    |> validate_number(:version, greater_than: 0)
    |> validate_payload()
    |> unique_constraint([:circle_id, :version], error_key: :version)
  end

  # Minimal checks for payload keys the semantics makes mandatory; the
  # command layer owns full shape validation (same split as the task
  # journal). The holder is the actor of circle_created; name and
  # description are free, unattested text.
  defp validate_payload(changeset) do
    type = get_field(changeset, :type)
    payload = get_field(changeset, :payload) || %{}

    case type do
      "circle_created" ->
        require_payload_key(changeset, payload, "name")

      "circle_invited" ->
        changeset
        |> require_payload_key(payload, "invitation_id")
        |> require_payload_key(payload, "invitee_id")

      type
      when type in ~w(circle_invitation_accepted circle_invitation_declined circle_left) ->
        require_payload_key(changeset, payload, "invitation_id")

      _ ->
        changeset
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
