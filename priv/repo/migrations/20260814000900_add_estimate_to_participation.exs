defmodule Sponte.Repo.Migrations.AddEstimateToParticipation do
  use Ecto.Migration

  def change do
    alter table(:participation_projection) do
      add :estimate_date, :date
      add :estimate_since, :utc_datetime_usec
    end
  end
end
