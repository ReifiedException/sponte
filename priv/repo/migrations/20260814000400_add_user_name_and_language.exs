defmodule Sponte.Repo.Migrations.AddUserNameAndLanguage do
  use Ecto.Migration

  # Pure add migration — `change/0` rolls back correctly (policy §3.6).
  def change do
    alter table(:users) do
      # Display name; the UI falls back to the email local part.
      add :name, :text
      # Interface language is a person's setting, not the organization's.
      add :language, :text, null: false, default: "uk"
    end

    create constraint(:users, :users_language_check, check: "language IN ('uk', 'en', 'ru')")
  end
end
