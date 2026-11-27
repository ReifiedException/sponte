defmodule Sponte.Journal.TaskProjection do
  @moduledoc """
  Current task state. Updated only by the projector, in the event's
  transaction. "Moving / waiting / cooling" is not stored here — it is
  computed at read time from `last_activity_at` and participants' waits.
  """

  use Ecto.Schema

  @primary_key false
  schema "task_projection" do
    field :task_id, Ecto.UUID, primary_key: true
    field :title, :string
    field :description, :string
    field :open, :boolean, default: true
    field :last_activity_at, :utc_datetime_usec
    field :archived_at, :utc_datetime_usec
  end
end
