# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test.
defmodule SponteWeb.TimeZoneLiveTest do
  @moduledoc "Task 040 on the pages: the browser's zone from the connect params."

  use SponteWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Sponte.Accounts.Scope
  alias Sponte.{Coordination, Journal}
  alias SponteWeb.Vocabulary

  setup :register_and_log_in_user

  defp zone_of(view), do: :sys.get_state(view.pid).socket.assigns.time_zone

  defp live_in(conn, zone, path) do
    conn |> put_connect_params(%{"time_zone" => zone}) |> live(path)
  end

  # Kiritimati (UTC+14) and Etc/GMT+12 (UTC−12) are 26 hours apart:
  # their dates always differ, whatever the hour.
  @east "Pacific/Kiritimati"
  @west "Etc/GMT+12"

  defp today_in(zone), do: zone |> Sponte.TimeZone.now() |> DateTime.to_date()

  defp date_line_in(zone) do
    # As the page renders it: HTML-escaped ("п&#39;ятниця").
    Gettext.with_locale(SponteWeb.Gettext, "uk", fn ->
      zone
      |> Sponte.TimeZone.now()
      |> Vocabulary.date_line()
      |> Phoenix.HTML.html_escape()
      |> Phoenix.HTML.safe_to_string()
    end)
  end

  describe "the zone the browser names" do
    test "the board's date line is the browser's date", %{conn: conn} do
      for zone <- [@east, @west] do
        {:ok, view, _html} = live_in(conn, zone, ~p"/")

        assert zone_of(view) == zone
        assert render(view) =~ date_line_in(zone)
      end

      refute date_line_in(@east) == date_line_in(@west)
    end

    test "the overview's date line too", %{conn: conn} do
      {:ok, view, _html} = live_in(conn, @east, ~p"/overview")
      assert render(view) =~ date_line_in(@east)
    end

    test "an unknown name falls back to the instance zone, without an error", %{conn: conn} do
      for bad <- ["Mars/Olympus", "", "../../etc/passwd", String.duplicate("A", 500), 42] do
        {:ok, view, _html} = conn |> put_connect_params(%{"time_zone" => bad}) |> live(~p"/")
        assert zone_of(view) == Sponte.TimeZone.instance()
      end
    end

    test "no name at all — the instance zone", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/")
      assert zone_of(view) == Sponte.TimeZone.instance()
    end
  end

  describe "the estimate field keeps the viewer's today" do
    setup %{user: user} do
      {:ok, [created, _]} = Coordination.create_task(Scope.for_user(user), %{title: "Задача"})
      task_id = created.task_id

      {:ok, _} =
        Coordination.step_in(Scope.for_user(user), task_id, Journal.current_version(task_id))

      %{task_id: task_id}
    end

    defp open_estimate(conn, zone, task_id) do
      {:ok, view, _html} = live_in(conn, zone, ~p"/tasks/#{task_id}")
      view |> element("button[phx-click=estimate-open]") |> render_click()
      view
    end

    test "min is the viewer's today", %{conn: conn, task_id: task_id} do
      view = open_estimate(conn, @west, task_id)
      assert render(view) =~ ~s(min="#{Date.to_iso8601(today_in(@west))}")
    end

    test "the viewer's today is accepted even when UTC is a day ahead", %{
      conn: conn,
      task_id: task_id
    } do
      # In UTC−12 today is UTC's today or yesterday, depending on the hour.
      view = open_estimate(conn, @west, task_id)
      today = today_in(@west)

      view
      |> form("form[phx-submit=estimate]", %{"date" => Date.to_iso8601(today)})
      |> render_submit()

      assert Sponte.Repo.get_by!(Sponte.Journal.ParticipationProjection, task_id: task_id).estimate_date ==
               today
    end

    test "the viewer's yesterday is refused by the page", %{conn: conn, task_id: task_id} do
      view = open_estimate(conn, @east, task_id)
      version = Journal.current_version(task_id)
      yesterday = Date.add(today_in(@east), -1)

      html =
        view
        |> form("form[phx-submit=estimate]", %{"date" => Date.to_iso8601(yesterday)})
        |> render_submit()

      assert html =~ "Цей день уже позаду"
      assert Journal.current_version(task_id) == version
    end
  end
end
