# async: false — installs the global test clock (Sponte.ThrottleClock).
defmodule SponteWeb.SignInThrottleTest do
  @moduledoc """
  Throttling of the three unauthenticated doors (task 034) at the
  limits of `config/config.exs`: password sign-in (5 failures per email
  / 20 per client in 15 minutes), sign-in link and registration emails
  (3 per email in 15 minutes / 30 per client in 60 minutes, one shared
  class).
  """

  use SponteWeb.ConnCase, async: false

  # Throttled requests log a warning each; the tests that check it
  # capture it themselves.
  @moduletag :capture_log

  import Ecto.Query
  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import Sponte.AccountsFixtures

  alias Sponte.Accounts.User
  alias Sponte.{Repo, ThrottleClock}

  setup do
    ThrottleClock.install()
    :ok
  end

  # A request from the proxy on loopback, for one client address.
  defp from_client(ip), do: build_conn() |> put_req_header("x-forwarded-for", ip)

  defp unique_email, do: "nobody#{System.unique_integer([:positive])}@example.com"

  defp drain_mailbox do
    receive do
      {:email, _} -> drain_mailbox()
    after
      0 -> :ok
    end
  end

  # Database queries issued by the calling process while `fun` runs.
  defp count_queries(fun) do
    handler_id = {__MODULE__, make_ref()}
    :telemetry.attach(handler_id, [:sponte, :repo, :query], &__MODULE__.forward_query/4, self())

    try do
      result = fun.()
      {result, drain_queries(0)}
    after
      :telemetry.detach(handler_id)
    end
  end

  def forward_query(_event, _measurements, _metadata, pid) do
    if self() == pid, do: send(pid, :repo_query)
  end

  def forward_query_of(_event, _measurements, _metadata, {source, target}) do
    if self() == source, do: send(target, :repo_query)
  end

  defp drain_queries(n) do
    receive do
      :repo_query -> drain_queries(n + 1)
    after
      0 -> n
    end
  end

  # -- Password ---------------------------------------------------------------

  defp post_password(conn, email, password) do
    post(conn, ~p"/users/log-in", %{"user" => %{"email" => email, "password" => password}})
  end

  defp signed_in?(conn), do: get_session(conn, :user_token) != nil

  # Everything the client sees of the answer.
  defp answer(conn) do
    %{
      status: conn.status,
      location: get_resp_header(conn, "location"),
      body: conn.resp_body,
      flash: conn.assigns.flash
    }
  end

  defp fail_password(conn, email, n) do
    for _ <- 1..n do
      refute conn |> post_password(email, "wrong password!") |> signed_in?()
    end
  end

  describe "password: limit per email" do
    setup do
      %{user: user_fixture() |> set_password(), client: unique_client_ip()}
    end

    test "after 5 failures even the right password is refused", %{user: user, client: client} do
      fail_password(from_client(client), user.email, 5)

      log =
        capture_log(fn ->
          refute from_client(client)
                 |> post_password(user.email, valid_user_password())
                 |> signed_in?()
        end)

      assert log =~ "sign-in throttled: door=password key=email"
      refute log =~ user.email
      refute log =~ valid_user_password()
    end

    test "counts per email across clients, case-insensitively", %{user: user} do
      for _ <- 1..5,
          do:
            from_client(unique_client_ip())
            |> post_password(String.upcase(user.email), "wrong password!")

      capture_log(fn ->
        refute from_client(unique_client_ip())
               |> post_password(user.email, valid_user_password())
               |> signed_in?()
      end)
    end

    test "a throttled attempt touches neither the database nor bcrypt", %{
      user: user,
      client: client
    } do
      fail_password(from_client(client), user.email, 5)

      capture_log(fn ->
        {conn, queries} =
          count_queries(fn ->
            from_client(client) |> post_password(user.email, valid_user_password())
          end)

        # No user lookup at all — so no password hash is ever compared,
        # and the right password does not get in.
        assert queries == 0
        refute signed_in?(conn)
      end)

      # Control: below the limit the same request does reach the database.
      {_conn, queries} =
        count_queries(fn ->
          from_client(unique_client_ip()) |> post_password(unique_email(), "wrong password!")
        end)

      assert queries > 0
    end

    test "the throttled answer is the wrong-password answer, byte for byte", %{user: user} do
      wrong = from_client(unique_client_ip()) |> post_password(user.email, "wrong password!")
      fail_password(from_client(unique_client_ip()), user.email, 4)

      capture_log(fn ->
        throttled_wrong =
          from_client(unique_client_ip()) |> post_password(user.email, "wrong password!")

        throttled_right =
          from_client(unique_client_ip()) |> post_password(user.email, valid_user_password())

        assert answer(throttled_wrong) == answer(wrong)
        assert answer(throttled_right) == answer(wrong)
        assert answer(wrong).location == ["/users/log-in"]
        assert answer(wrong).flash["error"] == "That email and password don't match."
      end)
    end

    test "when the window ends, the right password gets in again", %{user: user, client: client} do
      fail_password(from_client(client), user.email, 6)

      refute from_client(client)
             |> post_password(user.email, valid_user_password())
             |> signed_in?()

      ThrottleClock.advance(:timer.minutes(15))

      assert from_client(client)
             |> post_password(user.email, valid_user_password())
             |> signed_in?()
    end

    test "a successful sign-in clears the email counter", %{user: user} do
      fail_password(from_client(unique_client_ip()), user.email, 4)

      assert from_client(unique_client_ip())
             |> post_password(user.email, valid_user_password())
             |> signed_in?()

      # Without the reset this would be failures 5–8 and the sign-in 9th.
      fail_password(from_client(unique_client_ip()), user.email, 4)

      assert from_client(unique_client_ip())
             |> post_password(user.email, valid_user_password())
             |> signed_in?()

      # And the counter still works after a reset: five more failures
      # lock the address again.
      fail_password(from_client(unique_client_ip()), user.email, 5)

      refute from_client(unique_client_ip())
             |> post_password(user.email, valid_user_password())
             |> signed_in?()
    end
  end

  describe "password: limit per client" do
    test "after 20 failures with different emails, the client is refused", %{} do
      client = unique_client_ip()
      user = user_fixture() |> set_password()

      for _ <- 1..20, do: from_client(client) |> post_password(unique_email(), "wrong password!")

      log =
        capture_log(fn ->
          refute from_client(client)
                 |> post_password(user.email, valid_user_password())
                 |> signed_in?()
        end)

      assert log =~ "sign-in throttled: door=password key=client"

      # Another client is not affected.
      assert from_client(unique_client_ip())
             |> post_password(user.email, valid_user_password())
             |> signed_in?()
    end

    test "successful sign-ins do not count against the client" do
      client = unique_client_ip()
      users = for _ <- 1..25, do: user_fixture() |> set_password()

      for user <- users do
        assert from_client(client)
               |> post_password(user.email, valid_user_password())
               |> signed_in?()
      end

      # The 25 successes left the whole failure allowance: 20 failures,
      # and only then is the client refused.
      for _ <- 1..20, do: from_client(client) |> post_password(unique_email(), "wrong password!")

      refute from_client(client)
             |> post_password(hd(users).email, valid_user_password())
             |> signed_in?()
    end

    test "when the window ends, the client gets in again" do
      client = unique_client_ip()
      user = user_fixture() |> set_password()
      for _ <- 1..21, do: from_client(client) |> post_password(unique_email(), "wrong password!")

      refute from_client(client)
             |> post_password(user.email, valid_user_password())
             |> signed_in?()

      ThrottleClock.advance(:timer.minutes(15))

      assert from_client(client)
             |> post_password(user.email, valid_user_password())
             |> signed_in?()
    end
  end

  describe "client key (task 041)" do
    # A /64 no other test uses: 2001:db8:<n>:<n>::/64.
    defp unique_net64 do
      n = System.unique_integer([:positive, :monotonic])

      # Lowercase hex, no zero group: the form :inet.ntoa/1 prints.
      hex = &(&1 |> Integer.to_string(16) |> String.downcase())
      "2001:db8:#{hex.(div(n, 65_535))}:#{hex.(rem(n, 65_535) + 1)}"
    end

    test "addresses of one IPv6 /64 share the client counter; another /64 does not" do
      net = unique_net64()
      user = user_fixture() |> set_password()

      # Twenty failures, each from a different address in the /64.
      for i <- 1..20 do
        from_client("#{net}::#{i}")
        |> post_password(unique_email(), "wrong password!")
      end

      refute from_client("#{net}::ffff")
             |> post_password(user.email, valid_user_password())
             |> signed_in?()

      assert from_client("#{unique_net64()}::1")
             |> post_password(user.email, valid_user_password())
             |> signed_in?()
    end

    test "an IPv4-mapped address counts as its IPv4 address" do
      ip = unique_client_ip()
      user = user_fixture() |> set_password()

      for _ <- 1..20,
          do: from_client("::ffff:#{ip}") |> post_password(unique_email(), "wrong password!")

      refute from_client(ip) |> post_password(user.email, valid_user_password()) |> signed_in?()
    end
  end

  describe "the log (task 041)" do
    defp throttle_lines(log),
      do: log |> String.split("\n") |> Enum.filter(&(&1 =~ "sign-in throttled"))

    test "one line per key and window, however many requests are refused" do
      client = unique_client_ip()
      user = user_fixture()

      first_window =
        capture_log(fn -> for _ <- 1..10, do: request_link(client, user.email) end)

      # Requests 4–10 were refused; only the 4th logged.
      assert [_] = throttle_lines(first_window)

      ThrottleClock.advance(:timer.minutes(15))

      next_window =
        capture_log(fn -> for _ <- 1..10, do: request_link(client, user.email) end)

      assert [_] = throttle_lines(next_window)
    end

    test "the line names the client key, never the email address" do
      client = unique_client_ip()
      user = user_fixture() |> set_password()
      net = unique_net64()

      log =
        capture_log(fn ->
          for _ <- 1..6, do: from_client(client) |> post_password(user.email, "wrong password!")
          for i <- 1..21, do: from_client("#{net}::#{i}") |> post_password(user.email, "x")
        end)

      assert [email_line, client_line] = throttle_lines(log)

      assert email_line =~ "door=password key=email client=#{client}"
      assert client_line =~ "door=password key=client client=#{net}::/64"

      for line <- [email_line, client_line] do
        refute line =~ user.email
        refute line =~ String.split(user.email, "@") |> hd()
      end
    end
  end

  describe "password change in settings" do
    test "is not throttled: the person is signed in already" do
      user = user_fixture() |> set_password()
      fail_password(from_client(unique_client_ip()), user.email, 6)

      conn =
        from_client(unique_client_ip())
        |> log_in_user(user)
        |> post(~p"/users/update-password", %{
          "user" => %{
            "email" => user.email,
            "password" => "a brand new password",
            "password_confirmation" => "a brand new password"
          }
        })

      assert redirected_to(conn) == ~p"/users/settings"
      assert signed_in?(conn)
      refute Phoenix.Flash.get(conn.assigns.flash, :error)
    end
  end

  # -- Sign-in link -----------------------------------------------------------

  # Submits the sign-in link form; returns where the page went and with
  # which flash — all the client gets to see.
  defp request_link(client, email) do
    conn = from_client(client)
    {:ok, lv, _html} = live(conn, ~p"/users/log-in")
    lv |> form("#login_form_magic", user: %{email: email}) |> render_submit()
    assert_redirect(lv)
  end

  describe "sign-in link" do
    test "after 3 emails to one address, the 4th is not sent; the answer is the same" do
      user = user_fixture()
      drain_mailbox()

      answers =
        for _ <- 1..3 do
          answer = request_link(unique_client_ip(), user.email)
          assert_email_sent(to: [{"", user.email}])
          answer
        end

      log =
        capture_log(fn ->
          send(self(), {:answer, request_link(unique_client_ip(), user.email)})
        end)

      assert_received {:answer, throttled}

      assert_no_email_sent()
      assert throttled == hd(answers)

      assert {"/users/log-in",
              %{"info" => "If this address is on the list, a sign-in link is on its way."}} =
               throttled

      assert log =~ "sign-in throttled: door=sign_in_link key=email"
    end

    test "after 30 requests from one client, the next is not sent" do
      client = unique_client_ip()
      user = user_fixture()
      for _ <- 1..30, do: request_link(client, unique_email())
      drain_mailbox()

      log = capture_log(fn -> request_link(client, user.email) end)

      assert_no_email_sent()
      assert log =~ "sign-in throttled: door=sign_in_link key=client"
    end

    test "a throttled request does not look the address up" do
      user = user_fixture()
      client = unique_client_ip()
      for _ <- 1..3, do: request_link(client, user.email)

      conn = from_client(client)
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      # The event runs in the LiveView process: count its queries there.
      handler_id = {__MODULE__, make_ref()}

      :telemetry.attach(
        handler_id,
        [:sponte, :repo, :query],
        &__MODULE__.forward_query_of/4,
        {lv.pid, self()}
      )

      try do
        capture_log(fn ->
          lv |> form("#login_form_magic", user: %{email: user.email}) |> render_submit()
        end)
      after
        :telemetry.detach(handler_id)
      end

      assert drain_queries(0) == 0
    end

    test "when the window ends, the email goes out again" do
      user = user_fixture()
      for _ <- 1..3, do: request_link(unique_client_ip(), user.email)
      drain_mailbox()
      request_link(unique_client_ip(), user.email)
      assert_no_email_sent()

      ThrottleClock.advance(:timer.minutes(15))
      request_link(unique_client_ip(), user.email)
      assert_email_sent(to: [{"", user.email}])
    end
  end

  # -- Registration -----------------------------------------------------------

  defp register(client, attrs) do
    conn = from_client(client)
    {:ok, lv, _html} = live(conn, ~p"/users/register")
    result = lv |> form("#registration_form", user: attrs) |> render_submit()

    case result do
      {:error, {:live_redirect, _}} -> assert_redirect(lv)
      html when is_binary(html) -> {:rendered, html}
    end
  end

  defp registered?(email), do: Repo.get_by(User, email: email) != nil

  describe "registration" do
    test "after 3 attempts for one address, the 4th sends nothing and answers as a success" do
      email = unique_email()

      # The first registers; the next two are refused as taken — each
      # attempt counts, since each could have sent an email.
      success = register(unique_client_ip(), valid_user_attributes(email: email))
      assert registered?(email)

      for _ <- 1..2 do
        assert {:rendered, html} =
                 register(unique_client_ip(), valid_user_attributes(email: email))

        assert html =~ "has already been taken"
      end

      drain_mailbox()

      log =
        capture_log(fn ->
          send(
            self(),
            {:answer, register(unique_client_ip(), valid_user_attributes(email: email))}
          )
        end)

      assert_received {:answer, throttled}

      # Not "already taken" any more: the answer of a successful
      # registration, and no email.
      assert throttled == success

      assert throttled ==
               {"/users/log-in",
                %{
                  "info" =>
                    "A confirmation email went to #{email} — the link inside finishes the registration."
                }}

      assert_no_email_sent()
      assert log =~ "sign-in throttled: door=registration key=email"
      assert Repo.aggregate(from(u in User, where: u.email == ^email), :count) == 1
    end

    test "sign-in links and registration share one limit per address" do
      email = unique_email()
      for _ <- 1..3, do: request_link(unique_client_ip(), email)

      capture_log(fn -> register(unique_client_ip(), valid_user_attributes(email: email)) end)

      refute registered?(email)
    end

    test "after 30 emails from one client, registration creates nothing" do
      client = unique_client_ip()
      for _ <- 1..30, do: request_link(client, unique_email())
      email = unique_email()
      drain_mailbox()

      log = capture_log(fn -> register(client, valid_user_attributes(email: email)) end)

      refute registered?(email)
      assert_no_email_sent()
      assert log =~ "sign-in throttled: door=registration key=client"
    end

    test "when the window ends, registration goes through again" do
      client = unique_client_ip()
      for _ <- 1..30, do: request_link(client, unique_email())
      refused = unique_email()
      register(client, valid_user_attributes(email: refused))
      refute registered?(refused)

      ThrottleClock.advance(:timer.minutes(60))
      email = unique_email()
      register(client, valid_user_attributes(email: email))

      assert registered?(email)
    end
  end
end
