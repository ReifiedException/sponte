defmodule SponteWeb.FileController do
  @moduledoc """
  Authorized file downloads (task 021, docs/attachments.md). The
  download inherits the task's visibility via `Sponte.Board.attachment/3`;
  every failure — bad id, missing file, invisible task, removed or
  redacted attachment — is one and the same 404, so an answer never
  confirms existence (the `/tasks/:id` pattern).

  Strictly `Content-Disposition: attachment`, never inline: user
  content rendered by the browser from the product's domain is XSS —
  a security boundary, not a UX choice.
  """

  use SponteWeb, :controller

  alias Sponte.{Board, Storage}

  # Not a traversal: both ids pass `Ecto.UUID.cast/1`, the attachment
  # comes from the projection behind a visibility check, and the path
  # is built from its application-generated `storage_key`, never from
  # request data. Owner: Igor. Review by: 2027-05-21.
  # sobelow_skip ["Traversal.SendDownload"]
  def show(conn, %{"task_id" => task_id, "id" => attachment_id}) do
    with {:ok, task_id} <- Ecto.UUID.cast(task_id),
         {:ok, attachment_id} <- Ecto.UUID.cast(attachment_id),
         %{} = attachment <- Board.attachment(conn.assigns.current_scope, task_id, attachment_id),
         {:ok, path} <- Storage.path(attachment.storage_key) do
      send_download(conn, {:file, path},
        filename: safe_filename(attachment.filename),
        content_type: attachment.content_type || "application/octet-stream",
        disposition: :attachment
      )
    else
      _ -> not_found(conn)
    end
  end

  # Defense in depth on top of Phoenix's own header encoding: the
  # stored name never carries control characters, quotes or path
  # separators into the response header or the saved-file name.
  defp safe_filename(filename) do
    filename
    |> String.replace(~r/[\x00-\x1f"\\\/]/, "_")
    |> case do
      "" -> "file"
      name -> name
    end
  end

  defp not_found(conn) do
    conn
    |> put_status(:not_found)
    |> put_view(html: SponteWeb.ErrorHTML)
    |> render(:"404")
    |> halt()
  end
end
