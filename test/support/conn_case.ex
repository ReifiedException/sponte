defmodule SponteWeb.ConnCase do
  @moduledoc """
  This module defines the test case to be used by
  tests that require setting up a connection.

  Such tests rely on `Phoenix.ConnTest` and also
  import other functionality to make it easier
  to build common data structures and query the data layer.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use SponteWeb.ConnCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  alias Sponte.Accounts.Scope

  using do
    quote do
      # The default endpoint for testing
      @endpoint SponteWeb.Endpoint

      use SponteWeb, :verified_routes

      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest
      import SponteWeb.ConnCase
      import SponteWeb.MarkupAssertions
    end
  end

  setup tags do
    Sponte.DataCase.setup_sandbox(tags)

    # Sign-in throttling counts by client address in a node-wide table
    # (task 034). As in production, the request comes from the proxy on
    # loopback with the client in X-Forwarded-For — a different client
    # for every test, so tests never share a counter.
    conn =
      Phoenix.ConnTest.build_conn()
      |> Plug.Conn.put_req_header("x-forwarded-for", unique_client_ip())

    {:ok, conn: conn}
  end

  @doc "A client address no other test in this run uses (198.18.0.0/15, RFC 2544)."
  def unique_client_ip do
    n = System.unique_integer([:positive, :monotonic])
    "198.#{18 + rem(div(n, 65_536), 2)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"
  end

  @doc """
  Setup helper that registers and logs in users.

      setup :register_and_log_in_user

  It stores an updated connection and a registered user in the
  test context.
  """
  def register_and_log_in_user(%{conn: conn} = context) do
    user = Sponte.AccountsFixtures.user_fixture()
    scope = Scope.for_user(user)

    opts =
      context
      |> Map.take([:token_authenticated_at])
      |> Enum.into([])

    %{conn: log_in_user(conn, user, opts), user: user, scope: scope}
  end

  @doc """
  Logs the given `user` into the `conn`.

  It returns an updated `conn`.
  """
  def log_in_user(conn, user, opts \\ []) do
    token = Sponte.Accounts.generate_user_session_token(user)

    maybe_set_token_authenticated_at(token, opts[:token_authenticated_at])

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> Plug.Conn.put_session(:user_token, token)
  end

  defp maybe_set_token_authenticated_at(_token, nil), do: nil

  defp maybe_set_token_authenticated_at(token, authenticated_at) do
    Sponte.AccountsFixtures.override_token_authenticated_at(token, authenticated_at)
  end
end
