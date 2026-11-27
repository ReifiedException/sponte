defmodule Sponte.FileLimits do
  @moduledoc """
  The instance's file limits (task 039): the largest file one may attach
  and the space one person's files may take, both in megabytes.

  Defaults live in `config/config.exs`; `config/runtime.exs` overrides
  them from `MAX_FILE_SIZE_MB` and `USER_FILE_QUOTA_MB` through
  `runtime_config/1`. As with the sign-in throttle, a malformed value
  stops the node from starting — a typo must not lift a limit.

  The quota counts space, not people: what a person attached and has not
  removed (nor had redacted), across all tasks, open or not. There is no
  view of who takes how much.
  """

  @mb 1024 * 1024

  @env_vars [
    max_file_size_mb: "MAX_FILE_SIZE_MB",
    user_quota_mb: "USER_FILE_QUOTA_MB"
  ]

  @doc "The largest file, in bytes."
  @spec max_file_size() :: pos_integer()
  def max_file_size, do: setting(:max_file_size_mb) * @mb

  @doc "The quota per person, in megabytes — the number the phrase shows."
  @spec user_quota_mb() :: pos_integer()
  def user_quota_mb, do: setting(:user_quota_mb)

  @doc "The quota per person, in bytes."
  @spec user_quota() :: pos_integer()
  def user_quota, do: user_quota_mb() * @mb

  defp setting(key), do: :sponte |> Application.fetch_env!(__MODULE__) |> Keyword.fetch!(key)

  @doc """
  The settings given in the environment, as config entries; an unset
  variable contributes nothing, so the default stays. `getenv` is
  `System.get_env/1` in `config/runtime.exs`. Raises on a malformed
  value — see `parse_mb!/2`.
  """
  @spec runtime_config((String.t() -> String.t() | nil)) :: keyword(pos_integer())
  def runtime_config(getenv) when is_function(getenv, 1) do
    for {key, var} <- @env_vars, value = getenv.(var), value != nil do
      {key, parse_mb!(var, value)}
    end
  end

  @doc """
  Parses a whole number of megabytes, at least 1. Anything else — `0`,
  an empty value, a fraction, garbage — raises, naming the variable.
  """
  @spec parse_mb!(String.t(), String.t()) :: pos_integer()
  def parse_mb!(var, value) when is_binary(var) and is_binary(value) do
    with [_, digits] <- Regex.run(~r/\A\s*(\d+)\s*\z/, value),
         mb when mb >= 1 <- String.to_integer(digits) do
      mb
    else
      _ ->
        raise ArgumentError,
              "#{var} must be a whole number of megabytes, at least 1 " <>
                "(for example 10), got: #{inspect(value)}"
    end
  end
end
