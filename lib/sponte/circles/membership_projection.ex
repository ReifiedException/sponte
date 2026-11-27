defmodule Sponte.Circles.MembershipProjection do
  @moduledoc """
  The fate of one circle invitation: `pending` → `member` / `declined`,
  `member` → `left`. Every membership is born from an invitation by the
  holder — there is no one-sided inclusion — and, unlike task
  involvement, it is non-monotonic: leaving extinguishes it. A
  re-invitation after declined or left is a new row with its own
  invitation_id and its own fate.

  Rows in any fate keep the circle visible to their user: they were
  called, they knew (what is non-monotonic is the future lens grant,
  not the awareness).
  """

  use Ecto.Schema

  @primary_key false
  schema "circle_membership_projection" do
    field :invitation_id, Ecto.UUID, primary_key: true
    field :circle_id, Ecto.UUID
    field :user_id, Ecto.UUID
    field :state, :string, default: "pending"
    field :invited_at, :utc_datetime_usec
    field :resolved_at, :utc_datetime_usec
  end
end
