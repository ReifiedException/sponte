defmodule Sponte.Storage.Local do
  @moduledoc """
  The storage for now: a directory on the local disk, outside the
  release (it must survive symlink deploys — prod default
  `/home/sponte/storage`, env `STORAGE_ROOT`, see docs/deployment.md;
  the directory belongs to the backup contour). Blobs are sharded by
  the first two characters of the key to keep directories small.
  """

  @behaviour Sponte.Storage

  # Not a traversal. `key` is an application-generated UUID, re-checked
  # by `blob_path/1` before it reaches the filesystem. `source_path` is
  # the LiveView upload temp file: holds only while the sole caller of
  # `Sponte.Coordination.attach_file/4` is `SponteWeb.TaskLive` passing
  # the path from `consume_uploaded_entries/3`.
  # Review trigger: a second caller of `attach_file/4` or the first
  # integration (follow-up 27). Owner: Igor. Review by: 2027-05-21.
  @impl true
  # sobelow_skip ["Traversal.FileModule"]
  def put(key, source_path) do
    target = blob_path(key)

    with :ok <- File.mkdir_p(Path.dirname(target)),
         {:ok, _} <- File.copy(source_path, target) do
      :ok
    else
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def path(key) do
    target = blob_path(key)
    if File.regular?(target), do: {:ok, target}, else: {:error, :not_found}
  end

  # Not a traversal: `key` is an application-generated UUID, re-checked
  # by `blob_path/1`. Owner: Igor. Review by: 2027-05-21.
  @impl true
  # sobelow_skip ["Traversal.FileModule"]
  def delete(key) do
    case File.rm(blob_path(key)) do
      :ok -> :ok
      {:error, :enoent} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp blob_path(key) do
    # The key is an application-generated UUID; the check keeps a
    # corrupt key from ever reaching the filesystem as a path.
    {:ok, _} = Ecto.UUID.cast(key)
    root = Keyword.fetch!(Application.fetch_env!(:sponte, :storage), :root)
    Path.join([root, String.slice(key, 0, 2), key])
  end
end
