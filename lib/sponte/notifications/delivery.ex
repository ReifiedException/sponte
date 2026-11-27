defmodule Sponte.Notifications.Delivery do
  @moduledoc """
  Per-email delivery log — the idempotency inside a batch. The cursor
  advances per batch, but Oban retries a failed job from the batch's
  start; without a per-email record every email sent before the crash
  would go out again through real SMTP. Recording happens after the
  send, so a crash between the two may duplicate exactly one email —
  at-least-once is the honest contract SMTP allows.

  A record means "handled": sent, or refused for good by the mailer
  because the address cannot be encoded (task 038) — such an email
  would fail the same way on every retry.
  """

  use Ecto.Schema

  import Ecto.Query

  alias Sponte.Repo

  @primary_key false
  schema "notification_delivery" do
    field :consumer, :string, primary_key: true
    field :key, :string, primary_key: true
    field :sent_at, :utc_datetime_usec
  end

  def sent?(consumer, key) do
    Repo.exists?(from d in __MODULE__, where: d.consumer == ^consumer and d.key == ^key)
  end

  def record(consumer, key) do
    Repo.insert!(
      %__MODULE__{consumer: consumer, key: key, sent_at: DateTime.utc_now()},
      on_conflict: :nothing,
      conflict_target: [:consumer, :key]
    )

    :ok
  end
end
