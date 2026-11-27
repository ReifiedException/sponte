defmodule Sponte.Repo.Migrations.CreateCircles do
  use Ecto.Migration

  # The circles journal follows the events discipline (append-only
  # trigger, one write path, projections in the same transaction) but
  # is a separate table: circle events never enter the task journal or
  # its public API. Unlike `events`, `event_id` here is NOT a public
  # cursor — no advisory lock serializes writes (see
  # `Sponte.Circles.Journal`).

  @event_types ~w(
    circle_created
    circle_invited circle_invitation_accepted circle_invitation_declined
    circle_left
  )

  def change do
    create table(:circle_events, primary_key: false) do
      add :event_id, :bigserial, primary_key: true
      add :circle_id, :uuid, null: false
      add :version, :integer, null: false
      add :actor_id, :uuid, null: false
      add :actor_kind, :text, null: false
      add :occurred_at, :utc_datetime_usec, null: false
      add :recorded_at, :utc_datetime_usec, null: false, default: fragment("now()")
      add :type, :text, null: false
      add :payload, :map, null: false, default: %{}
    end

    create unique_index(:circle_events, [:circle_id, :version])

    create constraint(:circle_events, :actor_kind_must_be_known,
             check: "actor_kind IN ('user', 'integration')"
           )

    types_sql = @event_types |> Enum.map_join(", ", &"'#{&1}'")

    create constraint(:circle_events, :type_must_be_known, check: "type IN (#{types_sql})")

    execute(
      """
      CREATE FUNCTION circle_events_append_only() RETURNS trigger AS $$
      BEGIN
        RAISE EXCEPTION 'circle_events journal is append-only';
      END;
      $$ LANGUAGE plpgsql
      """,
      "DROP FUNCTION circle_events_append_only()"
    )

    execute(
      """
      CREATE TRIGGER circle_events_append_only
      BEFORE UPDATE OR DELETE ON circle_events
      FOR EACH ROW EXECUTE FUNCTION circle_events_append_only()
      """,
      "DROP TRIGGER circle_events_append_only ON circle_events"
    )

    create table(:circle_projection, primary_key: false) do
      add :circle_id, :uuid, primary_key: true
      add :name, :text, null: false
      add :description, :text
      add :holder_id, references(:users, type: :uuid, on_delete: :restrict), null: false
      add :created_at, :utc_datetime_usec, null: false
    end

    create index(:circle_projection, [:holder_id])

    # Every membership is born from an invitation and keeps its fate:
    # pending -> member / declined, member -> left. Membership is
    # non-monotonic (leaving extinguishes it); a re-invitation after
    # declined or left is a new row with its own invitation_id.
    create table(:circle_membership_projection, primary_key: false) do
      add :invitation_id, :uuid, primary_key: true

      add :circle_id,
          references(:circle_projection, column: :circle_id, type: :uuid, on_delete: :restrict),
          null: false

      add :user_id, references(:users, type: :uuid, on_delete: :restrict), null: false
      add :state, :text, null: false, default: "pending"
      add :invited_at, :utc_datetime_usec, null: false
      add :resolved_at, :utc_datetime_usec
    end

    create index(:circle_membership_projection, [:circle_id])
    create index(:circle_membership_projection, [:user_id])

    create constraint(:circle_membership_projection, :state_must_be_known,
             check: "state IN ('pending', 'member', 'declined', 'left')"
           )

    create constraint(:circle_membership_projection, :resolved_states_need_timestamp,
             check: "(state = 'pending') = (resolved_at IS NULL)"
           )
  end
end
