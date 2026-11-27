defmodule Sponte.Repo.Migrations.CreateEvents do
  use Ecto.Migration

  @event_types ~w(
    task_created title_changed description_changed
    participation_joined participation_left role_changed
    invited invite_accepted invite_declined invite_redirected
    waiting waiting_resolved
    noted_time time_corrected
    commented content_revised content_redacted
    scope_extended
    linked unlinked
    completed reopened
    archived
  )

  def change do
    create table(:events, primary_key: false) do
      add :event_id, :bigserial, primary_key: true
      add :task_id, :uuid, null: false
      add :version, :integer, null: false
      add :actor_id, :uuid, null: false
      add :actor_kind, :text, null: false
      add :occurred_at, :utc_datetime_usec, null: false
      add :recorded_at, :utc_datetime_usec, null: false, default: fragment("now()")
      add :type, :text, null: false
      add :payload, :map, null: false, default: %{}
    end

    create unique_index(:events, [:task_id, :version])

    create constraint(:events, :actor_kind_must_be_known,
             check: "actor_kind IN ('user', 'integration')"
           )

    types_sql = @event_types |> Enum.map_join(", ", &"'#{&1}'")

    create constraint(:events, :type_must_be_known, check: "type IN (#{types_sql})")

    # Append-only: revising and redacting content are new events
    # (content_revised / content_redacted), not mutations of old ones.
    # Administrative full deletion is a separate procedure, out of MVP scope.
    execute(
      """
      CREATE FUNCTION events_append_only() RETURNS trigger AS $$
      BEGIN
        RAISE EXCEPTION 'events journal is append-only';
      END;
      $$ LANGUAGE plpgsql
      """,
      "DROP FUNCTION events_append_only()"
    )

    execute(
      """
      CREATE TRIGGER events_append_only
      BEFORE UPDATE OR DELETE ON events
      FOR EACH ROW EXECUTE FUNCTION events_append_only()
      """,
      "DROP TRIGGER events_append_only ON events"
    )
  end
end
