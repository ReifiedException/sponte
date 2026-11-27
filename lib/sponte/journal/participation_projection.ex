defmodule Sponte.Journal.ParticipationProjection do
  @moduledoc """
  A person's current participation in a task. A filled `left_at` means
  the participation has ended (the row remains: a former participant may
  reopen the task). `waiting_on` is the participant's active wait,
  `waiting_since` — when it started. `estimate_date` is the person's
  own "I think I'll be done by" date with `estimate_since` as its
  visible age (task 017); both clear when the participation exits the
  active role.
  """

  use Ecto.Schema

  @primary_key false
  schema "participation_projection" do
    field :task_id, Ecto.UUID, primary_key: true
    field :user_id, Ecto.UUID, primary_key: true
    field :role, :string
    field :waiting_on, :map
    field :waiting_since, :utc_datetime_usec
    field :estimate_date, :date
    field :estimate_since, :utc_datetime_usec
    field :joined_at, :utc_datetime_usec
    field :left_at, :utc_datetime_usec
  end
end
