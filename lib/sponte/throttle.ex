defmodule Sponte.Throttle do
  @moduledoc """
  Fixed-window counters for the unauthenticated doors (task 034): failed
  password sign-ins and emails sent to an address (sign-in link,
  registration confirmation), each counted by email address and by
  client address.

  One ETS table owned by this process. A counter lives under
  `{limit, key, window}`, where `window` is the index of the fixed
  window the event falls into; `hit/2` bumps it with a single
  `:ets.update_counter/4` — no read-compare-write race between
  concurrent requests. Each row carries the end of its window, and a
  sweep every minute deletes the rows whose window is over, so the
  table holds only the windows still open.

  Counters live in the memory of this node: a restart clears them. That
  is acceptable for a single-node instance (`docs/deployment.md`).

  The four limits are `{count, minutes}` pairs under
  `config :sponte, Sponte.Throttle` — defaults in `config/config.exs`,
  overridden from the environment in `config/runtime.exs` through
  `runtime_limits/1`. There is no way to switch throttling off.
  """

  use GenServer

  @table __MODULE__
  @sweep_every :timer.minutes(1)

  @limits [:password_email, :password_client, :mail_email, :mail_client]

  @env_vars [
    password_email: "THROTTLE_PASSWORD_EMAIL",
    password_client: "THROTTLE_PASSWORD_CLIENT",
    mail_email: "THROTTLE_MAIL_EMAIL",
    mail_client: "THROTTLE_MAIL_CLIENT"
  ]

  @type limit :: :password_email | :password_client | :mail_email | :mail_client

  ## Counting

  @doc """
  Counts one event for `key` under `limit` and says whether it is still
  within the limit: `:ok`, or `{:error, {:throttled, when}}` once the
  window holds more events than the limit allows. `when` is `:first`
  for the one event that crossed the limit in this window and `:again`
  for every event after it (task 041) — read off the value
  `update_counter` returns, so concurrent callers can never both see
  `:first`.
  """
  @spec hit(limit(), term()) :: :ok | {:error, {:throttled, :first | :again}}
  def hit(limit, key) when limit in @limits do
    {max, window_ms} = limit_of(limit)
    {row_key, expires_at} = row(limit, key, window_ms)

    count = :ets.update_counter(@table, row_key, {2, 1}, {row_key, 0, expires_at})

    cond do
      count <= max -> :ok
      count == max + 1 -> {:error, {:throttled, :first}}
      true -> {:error, {:throttled, :again}}
    end
  end

  @doc """
  Takes back one event counted by `hit/2` in the current window, never
  going below zero. A successful password sign-in uses it, so that
  only failures stay counted by client.
  """
  @spec refund(limit(), term()) :: :ok
  def refund(limit, key) when limit in @limits do
    {_max, window_ms} = limit_of(limit)
    {row_key, expires_at} = row(limit, key, window_ms)
    :ets.update_counter(@table, row_key, {2, -1, 0, 0}, {row_key, 0, expires_at})
    :ok
  end

  @doc "Clears the current window of `key` under `limit`."
  @spec reset(limit(), term()) :: :ok
  def reset(limit, key) when limit in @limits do
    {_max, window_ms} = limit_of(limit)
    {row_key, _expires_at} = row(limit, key, window_ms)
    :ets.delete(@table, row_key)
    :ok
  end

  @doc """
  Deletes every row whose window has ended. Runs every minute on its
  own; public for tests. Returns the number of rows deleted.
  """
  @spec sweep() :: non_neg_integer()
  def sweep do
    now = now_ms()
    :ets.select_delete(@table, [{{:_, :_, :"$1"}, [{:"=<", :"$1", now}], [true]}])
  end

  @doc "Rows currently held — open windows only, after a sweep."
  @spec size() :: non_neg_integer()
  def size, do: :ets.info(@table, :size)

  defp row(limit, key, window_ms) do
    window = Integer.floor_div(now_ms(), window_ms)
    {{limit, key, window}, (window + 1) * window_ms}
  end

  defp limit_of(limit) do
    {count, minutes} = :sponte |> Application.fetch_env!(__MODULE__) |> Keyword.fetch!(limit)
    {count, :timer.minutes(minutes)}
  end

  # A clock module with `now_ms/0` can replace the monotonic clock in
  # tests, so that a window can end without waiting for it.
  defp now_ms do
    case Application.get_env(:sponte, :throttle_clock) do
      nil -> System.monotonic_time(:millisecond)
      clock -> clock.now_ms()
    end
  end

  ## Configuration

  @doc """
  The limits set in the environment, as config entries; an unset
  variable contributes nothing, so the default from `config/config.exs`
  stays. `getenv` is `System.get_env/1` in `config/runtime.exs`.
  Raises on a malformed value — see `parse_limit!/2`.
  """
  @spec runtime_limits((String.t() -> String.t() | nil)) ::
          keyword({pos_integer(), pos_integer()})
  def runtime_limits(getenv) when is_function(getenv, 1) do
    for {limit, var} <- @env_vars, value = getenv.(var), value != nil do
      {limit, parse_limit!(var, value)}
    end
  end

  @doc """
  Parses `COUNT/MINUTES`, both whole numbers of at least 1. Anything else
  — `0`, an empty value, garbage — raises: a typo must stop the node
  from starting, not silently switch a limit off or back to a default.
  """
  @spec parse_limit!(String.t(), String.t()) :: {pos_integer(), pos_integer()}
  def parse_limit!(var, value) when is_binary(var) and is_binary(value) do
    with [_, count, minutes] <- Regex.run(~r/\A\s*(\d+)\/(\d+)\s*\z/, value),
         {count, minutes} when count >= 1 and minutes >= 1 <-
           {String.to_integer(count), String.to_integer(minutes)} do
      {count, minutes}
    else
      _ ->
        raise ArgumentError,
              "#{var} must be COUNT/MINUTES with both whole numbers of at least 1 " <>
                "(for example 5/15), got: #{inspect(value)}"
    end
  end

  ## Process

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl GenServer
  def init(_opts) do
    :ets.new(@table, [
      :set,
      :public,
      :named_table,
      read_concurrency: true,
      write_concurrency: true
    ])

    schedule_sweep()
    {:ok, nil}
  end

  @impl GenServer
  def handle_info(:sweep, state) do
    sweep()
    schedule_sweep()
    {:noreply, state}
  end

  defp schedule_sweep, do: Process.send_after(self(), :sweep, @sweep_every)
end
