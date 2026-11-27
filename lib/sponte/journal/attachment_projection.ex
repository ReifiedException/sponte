defmodule Sponte.Journal.AttachmentProjection do
  @moduledoc """
  A file attached to a task (docs/attachments.md). The journal carries
  the metadata; the blob lives in `Sponte.Storage` under `storage_key`.
  A filled `removed_at` means the file left ordinary access — removed
  by its author or redacted — while the row remains: the history still
  names the fact, and downloads check this one flag.
  """

  use Ecto.Schema

  @primary_key false
  schema "attachment_projection" do
    field :attachment_id, Ecto.UUID, primary_key: true
    field :task_id, Ecto.UUID
    field :filename, :string
    field :size, :integer
    field :content_type, :string
    field :storage_key, :string
    field :attached_by, Ecto.UUID
    field :attached_at, :utc_datetime_usec
    field :removed_at, :utc_datetime_usec
  end
end
