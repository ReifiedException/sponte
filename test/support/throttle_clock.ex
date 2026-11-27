defmodule Sponte.ThrottleClock do
  @moduledoc """
  A test clock for `Sponte.Throttle` (task 034): lets a test end a
  window without waiting for it. Global, so only `async: false` tests
  may install it — they run after every async test has finished.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  @key :throttle_test_now_ms

  def now_ms, do: Application.fetch_env!(:sponte, @key)

  @doc "Installs the clock at `start_ms` for the rest of the test."
  def install(start_ms \\ 1_000_000_000_000) do
    Application.put_env(:sponte, @key, start_ms)
    Application.put_env(:sponte, :throttle_clock, __MODULE__)

    on_exit(fn ->
      Application.delete_env(:sponte, :throttle_clock)
      Application.delete_env(:sponte, @key)
    end)
  end

  def advance(ms), do: Application.put_env(:sponte, @key, now_ms() + ms)
end
