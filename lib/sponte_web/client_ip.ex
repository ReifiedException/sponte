defmodule SponteWeb.ClientIP do
  @moduledoc """
  The client behind the reverse proxy, as a throttling key (task 034).
  One rule for HTTP requests and LiveView events alike.

  The endpoint listens on loopback only (task 033), so its immediate
  peer is the proxy on the same host. When the peer is loopback, the
  client is the **last** element of `X-Forwarded-For`: the proxy appended
  it. Everything to its left came from the client and is not trusted.
  When the peer is not loopback, or the header is absent or its last
  element is not an address, the peer itself is the client — a request
  that did not come through our proxy gains nothing by sending the
  header.

  The key is the address for IPv4 and the /64 network for IPv6
  (`2001:db8:1:2::/64`, task 041): an ordinary IPv6 client holds a whole
  /64, so a per-address key would let it step around the limit — and
  open a new counter row — with every request. An IPv4-mapped IPv6
  address (`::ffff:203.0.113.7`) is the IPv4 address it carries.
  """

  @doc "The client key of an HTTP request."
  @spec from_conn(Plug.Conn.t()) :: String.t()
  def from_conn(%Plug.Conn{} = conn), do: resolve(conn.remote_ip, conn.req_headers)

  @doc """
  The client key of a LiveView. Only callable from
  `mount/3`: it reads `connect_info` (`:peer_data` and `:x_headers`,
  enabled on the `/live` socket in `SponteWeb.Endpoint`).
  """
  @spec from_socket(Phoenix.LiveView.Socket.t()) :: String.t()
  def from_socket(%Phoenix.LiveView.Socket{} = socket) do
    peer =
      case Phoenix.LiveView.get_connect_info(socket, :peer_data) do
        %{address: address} -> address
        _ -> nil
      end

    resolve(peer, Phoenix.LiveView.get_connect_info(socket, :x_headers) || [])
  end

  @doc """
  The rule itself: `peer` is the immediate peer's address tuple (or
  `nil` when unknown), `headers` the request headers as
  `{lowercase_name, value}` pairs. Returns the client key.
  """
  @spec resolve(:inet.ip_address() | nil, [{String.t(), String.t()}]) :: String.t()
  def resolve(peer, headers) do
    with true <- loopback?(peer),
         {:ok, client} <- last_forwarded(headers) do
      key(client)
    else
      _ -> key(peer)
    end
  end

  # Several X-Forwarded-For lines are one list in order (RFC 9110 §5.3).
  defp last_forwarded(headers) do
    forwarded =
      for {"x-forwarded-for", value} <- headers,
          part <- String.split(value, ","),
          part = String.trim(part),
          part != "",
          do: part

    case List.last(forwarded) do
      nil -> :error
      last -> :inet.parse_strict_address(String.to_charlist(last))
    end
  end

  defp loopback?({127, _, _, _}), do: true
  defp loopback?({0, 0, 0, 0, 0, 0, 0, 1}), do: true
  defp loopback?({0, 0, 0, 0, 0, 0xFFFF, a, _}), do: div(a, 256) == 127
  defp loopback?(_), do: false

  defp key(nil), do: "unknown"
  defp key({_, _, _, _} = ipv4), do: ntoa(ipv4)

  defp key({0, 0, 0, 0, 0, 0xFFFF, hi, lo}),
    do: ntoa({div(hi, 256), rem(hi, 256), div(lo, 256), rem(lo, 256)})

  defp key({a, b, c, d, _, _, _, _}), do: ntoa({a, b, c, d, 0, 0, 0, 0}) <> "/64"

  defp ntoa(address), do: address |> :inet.ntoa() |> to_string()
end
