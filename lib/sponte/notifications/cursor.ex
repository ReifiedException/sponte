defmodule Sponte.Notifications.Cursor do
  @moduledoc """
  A journal consumer's saved position — one row per consumer. The
  cursor is what makes the consumer restart-proof: it lives in the
  database, not in a process, so delivery resumes where it stopped.
  """

  use Ecto.Schema

  import Ecto.Query

  alias Sponte.Repo

  @primary_key false
  schema "notification_cursor" do
    field :name, :string, primary_key: true
    field :cursor, :integer
  end

  @doc "The saved position, or 0 for a consumer that never ran."
  def get(name) do
    from(c in __MODULE__, where: c.name == ^name, select: c.cursor)
    |> Repo.one() || 0
  end

  @doc "Saves the position; the row is born on first save."
  def put(name, cursor) when is_integer(cursor) do
    Repo.insert!(%__MODULE__{name: name, cursor: cursor},
      on_conflict: [set: [cursor: cursor]],
      conflict_target: [:name]
    )

    :ok
  end
end
