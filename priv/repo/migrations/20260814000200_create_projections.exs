defmodule Sponte.Repo.Migrations.CreateProjections do
  use Ecto.Migration

  # Projections are updated in the same transaction as the event write.
  # FKs to users require phx.gen.auth to have run BEFORE this migration.
  # "Moving / waiting / cooling" is not stored — computed at read time.

  def change do
    create table(:task_projection, primary_key: false) do
      add :task_id, :uuid, primary_key: true
      add :title, :text, null: false
      add :description, :text
      add :open, :boolean, null: false, default: true
      add :last_activity_at, :utc_datetime_usec, null: false
    end

    create table(:participation_projection, primary_key: false) do
      add :task_id,
          references(:task_projection, column: :task_id, type: :uuid, on_delete: :restrict),
          primary_key: true

      add :user_id, references(:users, type: :uuid, on_delete: :restrict), primary_key: true
      add :role, :text, null: false
      add :waiting_on, :map
      add :waiting_since, :utc_datetime_usec
      add :joined_at, :utc_datetime_usec, null: false
      add :left_at, :utc_datetime_usec
    end

    create index(:participation_projection, [:user_id])

    create constraint(:participation_projection, :role_must_be_known,
             check: "role IN ('active', 'observer')"
           )

    create constraint(:participation_projection, :waiting_fields_together,
             check: "(waiting_on IS NULL) = (waiting_since IS NULL)"
           )

    create table(:link_projection, primary_key: false) do
      add :needed_by_task_id,
          references(:task_projection, column: :task_id, type: :uuid, on_delete: :restrict),
          primary_key: true

      add :depends_on_task_id,
          references(:task_projection, column: :task_id, type: :uuid, on_delete: :restrict),
          primary_key: true

      add :kind, :text, null: false
    end

    create index(:link_projection, [:depends_on_task_id])

    create constraint(:link_projection, :kind_must_be_known, check: "kind IN ('hard', 'soft')")

    create constraint(:link_projection, :no_self_link,
             check: "needed_by_task_id <> depends_on_task_id"
           )

    create table(:invitation_projection, primary_key: false) do
      add :invitation_id, :uuid, primary_key: true

      add :task_id,
          references(:task_projection, column: :task_id, type: :uuid, on_delete: :restrict),
          null: false

      add :invitee_id, references(:users, type: :uuid, on_delete: :restrict), null: false
      add :invited_by, references(:users, type: :uuid, on_delete: :restrict), null: false
      add :state, :text, null: false, default: "pending"
      add :context, :text
      add :redirected_to, references(:users, type: :uuid, on_delete: :restrict)
      add :invited_at, :utc_datetime_usec, null: false
    end

    create index(:invitation_projection, [:invitee_id])
    create index(:invitation_projection, [:task_id])

    create constraint(:invitation_projection, :state_must_be_known,
             check: "state IN ('pending', 'accepted', 'declined', 'redirected')"
           )

    create constraint(:invitation_projection, :redirected_needs_target,
             check: "(state = 'redirected') = (redirected_to IS NOT NULL)"
           )
  end
end
