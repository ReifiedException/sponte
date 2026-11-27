defmodule Sponte.Storage do
  @moduledoc """
  Blob storage behind an adapter (docs/attachments.md): the journal
  knows about the file, the blob lives here. Moving to S3-compatible
  storage is an adapter swap, not a change of semantics — though the
  `path/1` contract (a readable local path for `send_download/3`) will
  need a streaming counterpart there; that is the adapter's problem to
  bring, not the callers'.

  Keys are derived from `attachment_id`, never from the user-supplied
  filename — names are not to be trusted with a filesystem.

  Write order is fixed by task 021: the blob is written **before** the
  journal event (an orphaned blob is acceptable, an event without a
  blob is not), and erased **after** the removal event (erasure is
  idempotent, a repeat is safe).
  """

  @doc "Stores the file at `source_path` under `key`. Overwrites."
  @callback put(key :: String.t(), source_path :: Path.t()) :: :ok | {:error, term()}

  @doc "A readable local path to the blob, or `{:error, :not_found}`."
  @callback path(key :: String.t()) :: {:ok, Path.t()} | {:error, :not_found}

  @doc "Erases the blob. Idempotent: a missing blob is `:ok`."
  @callback delete(key :: String.t()) :: :ok | {:error, term()}

  def put(key, source_path), do: impl().put(key, source_path)
  def path(key), do: impl().path(key)
  def delete(key), do: impl().delete(key)

  defp impl, do: Keyword.fetch!(Application.fetch_env!(:sponte, :storage), :adapter)
end
