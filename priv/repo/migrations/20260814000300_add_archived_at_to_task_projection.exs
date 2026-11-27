defmodule Sponte.Repo.Migrations.AddArchivedAtToTaskProjection do
  use Ecto.Migration

  # The concept defines the archived event but gives the task projection
  # no field for it — boards need a filter. Recorded in
  # docs/journal-schema.md under deviations from the concept's letter.

  def change do
    alter table(:task_projection) do
      add :archived_at, :utc_datetime_usec
    end
  end
end
