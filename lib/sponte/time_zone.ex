defmodule Sponte.TimeZone do
  @moduledoc """
  Time zones for calendar dates (task 040).

  A person's calendar comes from their browser: the LiveSocket sends the
  IANA zone name on every connection (`SponteWeb.TimeZone`); it is
  checked against the zone database and kept in the socket's assigns
  only — never stored. Where there is no browser — emails, the daily
  digest cron, the first render before the socket connects — the
  instance's zone applies: `INSTANCE_TIME_ZONE`, `Etc/UTC` by default.
  No zone name is wired into the code.

  Convention for the code that turns a moment into a date: `now` is a
  `DateTime` in the viewer's zone, and dates shown to a person are taken
  in the zone of `now`. Rules shared by everyone — the cooling
  thresholds — are counted in UTC regardless (task 040 §3.1).
  """

  @doc "The instance's zone: emails, the digest cron, the first render."
  @spec instance() :: String.t()
  def instance, do: Application.fetch_env!(:sponte, :instance_time_zone)

  @doc "Whether `name` is a zone the database knows."
  @spec valid?(term()) :: boolean()
  def valid?(name) when is_binary(name) and byte_size(name) in 1..64 do
    match?({:ok, _}, DateTime.now(name, Tz.TimeZoneDatabase))
  end

  def valid?(_name), do: false

  @doc "The zone a client named, if the database knows it; otherwise the instance's."
  @spec from_client(term()) :: String.t()
  def from_client(name), do: if(valid?(name), do: name, else: instance())

  @doc "The current moment in `zone`."
  @spec now(String.t()) :: DateTime.t()
  def now(zone), do: DateTime.now!(zone, Tz.TimeZoneDatabase)

  @doc "`datetime`'s calendar date in the zone of `now` (task 040 convention)."
  @spec date_in_zone_of(DateTime.t(), DateTime.t()) :: Date.t()
  def date_in_zone_of(%DateTime{} = datetime, %DateTime{time_zone: zone}) do
    datetime |> DateTime.shift_zone!(zone, Tz.TimeZoneDatabase) |> DateTime.to_date()
  end

  @doc "Calendar days from `datetime` to `now`, both read in the zone of `now`."
  @spec calendar_days(DateTime.t(), DateTime.t()) :: integer()
  def calendar_days(%DateTime{} = datetime, %DateTime{} = now) do
    Date.diff(DateTime.to_date(now), date_in_zone_of(datetime, now))
  end

  @doc """
  The instance zone given in the environment, as a config entry; unset
  contributes nothing, so the default from `config/config.exs` stays.
  Raises on a name the zone database does not know — see `parse!/2`.
  """
  @spec runtime_config((String.t() -> String.t() | nil)) :: keyword(String.t())
  def runtime_config(getenv) when is_function(getenv, 1) do
    case getenv.("INSTANCE_TIME_ZONE") do
      nil -> []
      value -> [instance_time_zone: parse!("INSTANCE_TIME_ZONE", value)]
    end
  end

  @doc """
  An IANA zone name the database knows, such as `Etc/UTC`. Anything
  else — empty, misspelt, an offset like `+02:00` — raises: a wrong zone
  must stop the node from starting, not shift every date silently.
  """
  @spec parse!(String.t(), String.t()) :: String.t()
  def parse!(var, value) when is_binary(var) and is_binary(value) do
    name = String.trim(value)

    if valid?(name) do
      name
    else
      raise ArgumentError,
            "#{var} must be an IANA time zone name the zone database knows " <>
              "(for example Etc/UTC), got: #{inspect(value)}"
    end
  end
end
