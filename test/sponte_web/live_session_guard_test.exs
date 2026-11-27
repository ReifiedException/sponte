defmodule SponteWeb.LiveSessionGuardTest do
  @moduledoc """
  The router pipeline does not authorize LiveViews: live navigation
  inside one `live_session` runs over the open WebSocket and never
  passes the plugs (policy §3.5, task 030). These tests pin where every
  live route lives, which `on_mount` hooks guard it, and what live
  navigation actually does without a session.

  Limit: `Phoenix.LiveViewTest` always joins with a `"url"`, so these
  tests cannot reproduce a join that skips the `live_session` hooks
  (EEF-CVE-2026-126334); the defence there is the dependency version
  and the advisory gate (task 029). The second layer is checked here:
  every protected LiveView declares the auth hook in its own module
  (task 036), and a mount outside any `live_session` (`live_isolated/3`)
  refuses with a redirect.
  """

  use SponteWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Sponte.AccountsFixtures

  # The only live routes reachable without logging in. Everything else
  # is protected by default; adding a public live route means editing
  # this list on purpose.
  @public_live_paths ["/users/register", "/users/log-in", "/users/log-in/:token"]

  @protected_session :require_authenticated_user
  @public_session :current_user
  @auth_hook {SponteWeb.UserAuth, :require_authenticated}

  # Shape in phoenix_live_view 1.2.x:
  # {view, action, opts, %{name: session_name, extra: %{on_mount: [%{id: hook_id} | _]}}}
  defp live_routes do
    for %{metadata: %{phoenix_live_view: {view, _action, _opts, session}}} = route <-
          SponteWeb.Router.__routes__() do
      %{
        path: route.path,
        view: view,
        session: session.name,
        hooks: session |> Map.get(:extra, %{}) |> Map.get(:on_mount, []) |> Enum.map(& &1.id)
      }
    end
  end

  # The path of a full-page redirect, or the whole result when it is
  # anything else (a mount, a live redirect), so a failure shows it.
  defp full_page_redirect({:error, {:redirect, %{to: to}}}), do: URI.parse(to).path
  defp full_page_redirect(other), do: other

  defp protected_routes, do: Enum.reject(live_routes(), &(&1.path in @public_live_paths))

  defp protected_views, do: protected_routes() |> Enum.map(& &1.view) |> Enum.uniq()

  # Hooks declared with `on_mount` in the module itself, in order.
  defp module_hooks(view), do: Enum.map(view.__live__()[:lifecycle].mount, & &1.id)

  # Path parameters get a syntactically valid value: a fresh UUID.
  defp concrete(path) do
    path
    |> String.split("/")
    |> Enum.map_join("/", fn
      ":" <> _ -> Ecto.UUID.generate()
      segment -> segment
    end)
  end

  describe "принадлежность live-маршрутов к live_session" do
    test "в роутере есть и защищённые, и публичные live-маршруты" do
      # Guards the tests below against passing vacuously on an empty list.
      assert protected_routes() != []

      assert Enum.sort(
               Enum.map(live_routes(), & &1.path) -- Enum.map(protected_routes(), & &1.path)
             ) ==
               Enum.sort(@public_live_paths)
    end

    test "каждый непубличный live-маршрут — в защищённой сессии с хуком входа" do
      for route <- protected_routes() do
        assert route.session == @protected_session,
               "#{route.path} (#{inspect(route.view)}) is in live_session #{inspect(route.session)}"

        assert @auth_hook in route.hooks,
               "#{route.path} lacks on_mount #{inspect(@auth_hook)}: #{inspect(route.hooks)}"
      end
    end

    test "ни один live-маршрут не лежит в неявной сессии :default" do
      for route <- live_routes() do
        refute route.session == :default,
               "#{route.path} (#{inspect(route.view)}) is outside every live_session"
      end
    end

    test "список публичных путей совпадает с составом публичной сессии" do
      in_public_session =
        for route <- live_routes(), route.session == @public_session, do: route.path

      assert Enum.sort(in_public_session) == Enum.sort(@public_live_paths)
    end

    test "dev-маршрутов в test-окружении нет" do
      refute Enum.any?(SponteWeb.Router.__routes__(), &String.starts_with?(&1.path, "/dev"))
    end
  end

  describe "хук входа в самом модуле" do
    # The live_session hook can be skipped (EEF-CVE-2026-126334); the
    # module hook is the independent second layer. It must be first, so
    # that nothing else (sudo mode, mount/3) runs before the refusal.
    test "каждый LiveView защищённой сессии первым объявляет хук входа" do
      assert protected_views() != []

      for view <- protected_views() do
        assert List.first(module_hooks(view)) == @auth_hook,
               "#{inspect(view)} does not declare on_mount #{inspect(@auth_hook)} first: " <>
                 inspect(module_hooks(view))
      end
    end
  end

  describe "монтирование в обход live_session" do
    # live_isolated/3 mounts the module directly: no router, no
    # live_session hooks. Only the module hook stands in the way.
    test "без сессии каждый защищённый LiveView уводит на вход", %{conn: conn} do
      for view <- protected_views() do
        assert full_page_redirect(live_isolated(conn, view)) == "/users/log-in",
               "#{inspect(view)} did not refuse a mount without a session"
      end
    end

    test "контроль: с сессией тот же обход монтирует", %{conn: conn} do
      conn = log_in_user(conn, user_fixture())

      assert {:ok, _view, _html} = live_isolated(conn, SponteWeb.BoardLive)
    end
  end

  describe "живая навигация без сессии" do
    # Phoenix logs a warning for every cross-session navigate.
    @describetag :capture_log

    # Navigating from a :current_user LiveView to a protected one crosses
    # live_sessions. Phoenix never mounts the target over the socket: it
    # answers {:error, {:redirect, %{to: absolute_url}}} and the client
    # does a full page load. That answer is the same for a logged-in user (see
    # the control test), so the assertion that discriminates is the HTTP
    # request that follows: the plug pipeline must send it to log-in.
    for from <- ["/users/log-in", "/users/register"] do
      test "с #{from} ни один защищённый LiveView не монтируется", %{conn: conn} do
        for route <- protected_routes() do
          target = concrete(route.path)
          {:ok, view, _html} = live(conn, unquote(from))

          assert full_page_redirect(live_redirect(view, to: target)) == target,
                 "#{target} answered something other than a full-page redirect"

          assert redirected_to(get(conn, target)) == ~p"/users/log-in",
                 "#{target} over HTTP did not send an anonymous visitor to log-in"
        end
      end
    end

    test "контроль: вошедший получает тот же переход, но страница открывается", %{conn: conn} do
      conn = log_in_user(conn, user_fixture())
      {:ok, view, _html} = live(conn, ~p"/users/log-in")

      # Same full-page redirect as for an anonymous visitor: the
      # live_session boundary, not authentication, produces it.
      assert full_page_redirect(live_redirect(view, to: ~p"/")) == "/"

      # The difference is in the full page load that follows.
      assert {:ok, _view, _html} = live(conn, ~p"/")
    end
  end

  describe "живая навигация внутри защищённой сессии" do
    # Inside one live_session navigation stays on the socket and the
    # plugs never run; only on_mount stands between a revoked session
    # and the next page. The token is deleted after the first page is
    # mounted, as a log-out from another tab would.
    test "после отзыва сессии переход на любой защищённый путь уводит на вход" do
      user = user_fixture()

      for route <- protected_routes() do
        conn = log_in_user(build_conn(), user)
        {:ok, view, _html} = live(conn, ~p"/")
        Sponte.Accounts.delete_user_session_token(get_session(conn, :user_token))

        assert full_page_redirect(live_redirect(view, to: concrete(route.path))) ==
                 "/users/log-in",
               "#{route.path} mounted over live navigation with a revoked session"
      end
    end

    test "контроль: с действующей сессией переход внутри сессии монтирует", %{conn: conn} do
      conn = log_in_user(conn, user_fixture())
      {:ok, view, _html} = live(conn, ~p"/")

      assert {:ok, _view, _html} = live_redirect(view, to: ~p"/overview")
    end
  end

  describe "sudo-режим при живой навигации" do
    test "вне sudo-окна переход с / на настройки уводит на вход", %{conn: conn} do
      conn =
        log_in_user(conn, user_fixture(),
          token_authenticated_at: DateTime.add(DateTime.utc_now(:second), -11, :minute)
        )

      {:ok, view, _html} = live(conn, ~p"/")

      assert full_page_redirect(live_redirect(view, to: ~p"/users/settings")) == "/users/log-in"
    end

    test "контроль: в sudo-окне тот же переход монтирует настройки", %{conn: conn} do
      conn = log_in_user(conn, user_fixture())
      {:ok, view, _html} = live(conn, ~p"/")

      assert {:ok, _view, _html} = live_redirect(view, to: ~p"/users/settings")
    end
  end
end
