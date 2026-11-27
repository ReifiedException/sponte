defmodule SponteWeb.SignInThrottle do
  @moduledoc """
  What the unauthenticated doors count, and in what order (task 034).
  The counters themselves are `Sponte.Throttle`.

  Every call happens **before** the database is touched and before
  bcrypt runs: a throttled request costs the server a hash lookup in
  ETS, nothing more. The client counter is consulted first, so one
  client cannot create more email counters than its own limit allows.

  A throttled key logs one warning per window — on the request that
  crossed the limit, not on every request after it (task 041), so being
  throttled cannot fill the server log. The line names the door, the
  kind of key and the client key (IPv4 address or IPv6 /64): who is
  knocking. Never the email address — that is the victim's — nor a
  password or token. The caller answers exactly as it would have
  without the limit (task 034 §2.4), so the response does not tell a
  throttled request apart.
  """

  require Logger

  alias Sponte.Throttle

  @doc """
  Counts a password sign-in attempt. Counted before the check, so that
  the check stays one atomic step; `password_succeeded/2` takes a
  successful attempt back, leaving only failures counted.
  """
  @spec password_attempt(String.t(), String.t()) :: :ok | {:error, :throttled}
  def password_attempt(email, client) do
    with :ok <- hit(:password, :password_client, client, client) do
      hit(:password, :password_email, normalize(email), client)
    end
  end

  @doc """
  A successful password sign-in clears the email counter and takes the
  attempt back from the client counter.
  """
  @spec password_succeeded(String.t(), String.t()) :: :ok
  def password_succeeded(email, client) do
    Throttle.reset(:password_email, normalize(email))
    Throttle.refund(:password_client, client)
  end

  @doc """
  Counts an email about to be sent to `email` — a sign-in link or a
  registration confirmation; one class, shared limits. `door` names the
  door for the log only.
  """
  @spec mail(String.t(), String.t(), :sign_in_link | :registration) :: :ok | {:error, :throttled}
  def mail(email, client, door) when door in [:sign_in_link, :registration] do
    with :ok <- hit(door, :mail_client, client, client) do
      hit(door, :mail_email, normalize(email), client)
    end
  end

  defp hit(door, limit, key, client) do
    case Throttle.hit(limit, key) do
      :ok ->
        :ok

      {:error, {:throttled, :first}} ->
        by = if limit in [:password_email, :mail_email], do: "email", else: "client"
        Logger.warning("sign-in throttled: door=#{door} key=#{by} client=#{client}")
        {:error, :throttled}

      {:error, {:throttled, :again}} ->
        {:error, :throttled}
    end
  end

  # The users table compares emails as citext, i.e. case-insensitively:
  # the counter key folds case the same way, so `A@x.com` and `a@x.com`
  # share one counter as they share one account.
  defp normalize(email) when is_binary(email), do: String.downcase(email)
end
