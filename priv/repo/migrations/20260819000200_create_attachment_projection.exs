defmodule Sponte.Repo.Migrations.CreateAttachmentProjection do
  use Ecto.Migration

  # Task 021 (docs/attachments.md): the journal knows about the file,
  # the blob lives in storage beside it. A removed (or redacted) file
  # keeps its row with `removed_at` set — the projection mirrors the
  # journal, and downloads check this single flag.

  def change do
    create table(:attachment_projection, primary_key: false) do
      add :attachment_id, :uuid, primary_key: true

      add :task_id,
          references(:task_projection, column: :task_id, type: :uuid, on_delete: :restrict),
          null: false

      add :filename, :text, null: false
      add :size, :bigint, null: false
      add :content_type, :text
      add :storage_key, :text, null: false
      add :attached_by, references(:users, type: :uuid, on_delete: :restrict), null: false
      add :attached_at, :utc_datetime_usec, null: false
      add :removed_at, :utc_datetime_usec
    end

    create index(:attachment_projection, [:task_id])
  end
end
