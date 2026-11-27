defmodule Sponte.Circles.CircleProjection do
  @moduledoc """
  The current state of a circle. The holder is the actor of the
  `circle_created` event; name and description are free, unattested
  text (attestation — the official badge — is a separate, later
  concern, docs/org-lens.md). A circle has no completion, no waits,
  no temperature — it is not a task.
  """

  use Ecto.Schema

  @primary_key false
  schema "circle_projection" do
    field :circle_id, Ecto.UUID, primary_key: true
    field :name, :string
    field :description, :string
    field :holder_id, Ecto.UUID
    field :created_at, :utc_datetime_usec
  end
end
