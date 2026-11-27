defmodule Sponte.Journal.InvitationProjection do
  @moduledoc """
  The fate of an invitation. Every invitation is a first-class entity:
  it is visible which one was accepted, which declined, which redirected
  and to whom. A redirect spawns a new invitation (a separate `invited`
  event with a new `invitation_id`) — this row only records the outcome
  of the old one.
  """

  use Ecto.Schema

  @primary_key false
  schema "invitation_projection" do
    field :invitation_id, Ecto.UUID, primary_key: true
    field :task_id, Ecto.UUID
    field :invitee_id, Ecto.UUID
    field :invited_by, Ecto.UUID
    field :state, :string, default: "pending"
    field :context, :string
    field :redirected_to, Ecto.UUID
    field :invited_at, :utc_datetime_usec
  end
end
