defmodule Sponte.Journal.LinkProjection do
  @moduledoc """
  A link between tasks: `needed_by_task_id` depends on
  `depends_on_task_id`. A hard link forbids exactly one thing —
  completing the dependent task before the required one is completed.
  Hard-link cycles are rejected (recursive CTE check when the `linked`
  event is written).
  """

  use Ecto.Schema

  @primary_key false
  schema "link_projection" do
    field :needed_by_task_id, Ecto.UUID, primary_key: true
    field :depends_on_task_id, Ecto.UUID, primary_key: true
    field :kind, :string
  end
end
