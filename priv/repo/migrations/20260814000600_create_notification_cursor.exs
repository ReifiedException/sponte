defmodule Sponte.Repo.Migrations.CreateNotificationCursor do
  use Ecto.Migration

  # One row per journal consumer; notifications are the first one.
  # The cursor is the public journal contract: a consumer keeps its own
  # position and catches up after downtime (docs/journal-schema.md).
  def change do
    create table(:notification_cursor, primary_key: false) do
      add :name, :text, primary_key: true
      add :cursor, :bigint, null: false, default: 0
    end
  end
end
