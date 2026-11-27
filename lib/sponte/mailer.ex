defmodule Sponte.Mailer do
  @moduledoc """
  The application mailer. One addition to `Swoosh.Mailer`: an address
  whose domain cannot be encoded to ASCII is refused before it reaches
  the adapter (task 038).

  Swoosh punycodes every address domain with `:idna.utf8_to_ascii/1`
  when it renders the message, and since idna 8 that call exits on a
  domain with an empty label, an invalid `xn--` label or more than 253
  characters. An exit in a LiveView takes the page down; in an Oban job
  it fails the job, which then retries forever on the same email. So
  the check runs here, with the very same call: `User.email_changeset/3`
  refuses such an address at the door, and `deliver/2` refuses to send
  to one that is already stored — `{:error, {:unencodable_address, _}}`
  and a warning, never an exit.
  """

  use Swoosh.Mailer, otp_app: :sponte

  require Logger

  @doc """
  Whether Swoosh can render the address: its domain passes
  `:idna.utf8_to_ascii/1`. Splits exactly as `Swoosh.Email.Render`
  does — anything but one `@` is left untouched there, so it is
  encodable here.
  """
  def encodable_address?(address) when is_binary(address) do
    case String.split(address, "@") do
      [_local, domain] ->
        try do
          _ = :idna.utf8_to_ascii(domain)
          true
        catch
          _kind, _reason -> false
        end

      _ ->
        true
    end
  end

  @doc """
  `:ok` when every address is encodable; otherwise logs a warning and
  returns `{:error, {:unencodable_address, bad_addresses}}`. For a
  caller that must stop before the email exists — say, before a sign-in
  token is stored for an address no email can reach.
  """
  def check_addresses(addresses) when is_list(addresses) do
    case Enum.reject(addresses, &encodable_address?/1) do
      [] ->
        :ok

      bad ->
        # The domain says what went wrong; the local part is nobody's
        # business in a log.
        domains = Enum.map(bad, fn address -> address |> String.split("@") |> List.last() end)

        Logger.warning(
          "email not sent: address domain cannot be encoded to ASCII: #{inspect(domains)}"
        )

        {:error, {:unencodable_address, bad}}
    end
  end

  @doc """
  `Swoosh.Mailer.deliver/2`, except that an email with an address
  Swoosh cannot render is not handed to the adapter: see
  `check_addresses/1`.
  """
  def deliver(%Swoosh.Email{} = email, config \\ []) do
    with :ok <- check_addresses(addresses(email)) do
      super(email, config)
    end
  end

  # Every address field Swoosh renders.
  defp addresses(%Swoosh.Email{} = email) do
    [email.from, email.reply_to, email.to, email.cc, email.bcc]
    |> List.flatten()
    |> Enum.flat_map(fn
      {_name, address} when is_binary(address) -> [address]
      _ -> []
    end)
  end
end
