defmodule Sponte.Repo.Migrations.CreateNotificationDelivery do
  use Ecto.Migration

  def change do
    create table(:notification_delivery, primary_key: false) do
      add :consumer, :string, primary_key: true
      add :key, :string, primary_key: true
      add :sent_at, :utc_datetime_usec, null: false
    end
  end
end
