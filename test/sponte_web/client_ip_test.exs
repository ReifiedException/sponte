defmodule SponteWeb.ClientIPTest do
  use SponteWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SponteWeb.ClientIP

  defp xff(value), do: [{"x-forwarded-for", value}]

  describe "the rule" do
    test "loopback peer: the last X-Forwarded-For element, not the forged ones before it" do
      assert ClientIP.resolve({127, 0, 0, 1}, xff("6.6.6.6, 203.0.113.7")) == "203.0.113.7"
    end

    test "several header lines are one list; the last element of the last line wins" do
      headers = xff("6.6.6.6") ++ xff("7.7.7.7, 203.0.113.7")
      assert ClientIP.resolve({127, 0, 0, 1}, headers) == "203.0.113.7"
    end

    test "IPv6 loopback and IPv4-mapped loopback count as the proxy" do
      assert ClientIP.resolve({0, 0, 0, 0, 0, 0, 0, 1}, xff("203.0.113.7")) == "203.0.113.7"

      assert ClientIP.resolve({0, 0, 0, 0, 0, 0xFFFF, 0x7F00, 1}, xff("203.0.113.7")) ==
               "203.0.113.7"
    end

    test "an IPv6 client is keyed by its /64 network (task 041)" do
      assert ClientIP.resolve({127, 0, 0, 1}, xff("2001:db8:1:2:aaaa::1")) == "2001:db8:1:2::/64"
    end

    test "two addresses of one /64 share a key; of different /64s they do not" do
      one = ClientIP.resolve({127, 0, 0, 1}, xff("2001:db8:1:2::1"))
      same_net = ClientIP.resolve({127, 0, 0, 1}, xff("2001:db8:1:2:ffff:ffff:ffff:ffff"))
      next_net = ClientIP.resolve({127, 0, 0, 1}, xff("2001:db8:1:3::1"))

      assert one == same_net
      refute one == next_net
    end

    test "an IPv4-mapped IPv6 address is its IPv4 address" do
      assert ClientIP.resolve({127, 0, 0, 1}, xff("::ffff:203.0.113.7")) ==
               ClientIP.resolve({127, 0, 0, 1}, xff("203.0.113.7"))

      assert ClientIP.resolve({127, 0, 0, 1}, xff("::ffff:203.0.113.7")) == "203.0.113.7"
    end

    test "an IPv6 peer that is not loopback is keyed by /64 too" do
      assert ClientIP.resolve({0x2001, 0xDB8, 0, 5, 1, 2, 3, 4}, xff("203.0.113.7")) ==
               "2001:db8:0:5::/64"
    end

    test "a peer that is not loopback: the header is ignored" do
      assert ClientIP.resolve({198, 51, 100, 9}, xff("203.0.113.7")) == "198.51.100.9"
    end

    test "no header, or a last element that is not an address: the peer" do
      assert ClientIP.resolve({127, 0, 0, 1}, []) == "127.0.0.1"
      assert ClientIP.resolve({127, 0, 0, 1}, xff("203.0.113.7, not-an-ip")) == "127.0.0.1"
      assert ClientIP.resolve({127, 0, 0, 1}, xff(" , ")) == "127.0.0.1"
    end

    test "an unknown peer" do
      assert ClientIP.resolve(nil, xff("203.0.113.7")) == "unknown"
    end
  end

  describe "HTTP requests" do
    test "loopback peer with a two-element header: the last one" do
      conn =
        build_conn()
        |> Map.put(:remote_ip, {127, 0, 0, 1})
        |> put_req_header("x-forwarded-for", "6.6.6.6, 203.0.113.7")

      assert ClientIP.from_conn(conn) == "203.0.113.7"
    end

    test "a peer that is not loopback: the header is ignored" do
      conn =
        build_conn()
        |> Map.put(:remote_ip, {198, 51, 100, 9})
        |> put_req_header("x-forwarded-for", "203.0.113.7")

      assert ClientIP.from_conn(conn) == "198.51.100.9"
    end
  end

  describe "LiveView (connect_info)" do
    defp client_ip_of(conn, path) do
      {:ok, view, _html} = live(conn, path)
      :sys.get_state(view.pid).socket.assigns.client_ip
    end

    test "loopback peer with a two-element header: the last one" do
      conn =
        build_conn()
        |> Plug.Test.put_peer_data(%{address: {127, 0, 0, 1}, port: 40_000, ssl_cert: nil})
        |> put_req_header("x-forwarded-for", "6.6.6.6, 203.0.113.7")

      assert client_ip_of(conn, ~p"/users/log-in") == "203.0.113.7"
      assert client_ip_of(conn, ~p"/users/register") == "203.0.113.7"
    end

    test "a peer that is not loopback: the header is ignored" do
      conn =
        build_conn()
        |> Plug.Test.put_peer_data(%{address: {198, 51, 100, 9}, port: 40_000, ssl_cert: nil})
        |> put_req_header("x-forwarded-for", "203.0.113.7")

      assert client_ip_of(conn, ~p"/users/log-in") == "198.51.100.9"
      assert client_ip_of(conn, ~p"/users/register") == "198.51.100.9"
    end
  end
end
