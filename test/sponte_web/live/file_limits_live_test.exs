# async: false — changes the file limits in the application environment
# and holds the journal advisory lock for the whole test.
defmodule SponteWeb.FileLimitsLiveTest do
  @moduledoc "Task 039 on the task page: the upload limit and the quota refusal."

  use SponteWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Sponte.Accounts.Scope
  alias Sponte.{Coordination, FileLimits, Journal}

  setup :register_and_log_in_user

  defp set_limits!(limits) do
    previous = Application.fetch_env!(:sponte, FileLimits)
    Application.put_env(:sponte, FileLimits, Keyword.merge(previous, limits))
    on_exit(fn -> Application.put_env(:sponte, FileLimits, previous) end)
  end

  defp create_task!(user) do
    {:ok, [created, _]} = Coordination.create_task(Scope.for_user(user), %{title: "Задача"})
    created.task_id
  end

  defp attach_via_form(lv, name, content) do
    lv |> element("button", "Прикріпити файл…") |> render_click()

    input =
      file_input(lv, "form[phx-submit=attach]", :file, [
        %{name: name, content: content, type: "application/pdf"}
      ])

    render_upload(input, name)
    lv |> form("form[phx-submit=attach]") |> render_submit()
  end

  test "the upload limit is the instance setting", %{conn: conn, user: user} do
    set_limits!(max_file_size_mb: 3)
    task_id = create_task!(user)
    {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")

    assert :sys.get_state(lv.pid).socket.assigns.uploads.file.max_file_size == 3 * 1024 * 1024
  end

  test "over the quota: the accepted phrase, and no file", %{conn: conn, user: user} do
    set_limits!(max_file_size_mb: 1, user_quota_mb: 1)
    task_id = create_task!(user)
    {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")

    attach_via_form(lv, "перший.pdf", :binary.copy("x", 800 * 1024))
    version = Journal.current_version(task_id)

    attach_via_form(lv, "другий.pdf", :binary.copy("x", 300 * 1024))

    assert render(lv) =~
             "Ваші файли вже займають 0,8 з 1 МБ — приберіть зайві, щоб прикріпити ще."
             |> Phoenix.HTML.html_escape()
             |> Phoenix.HTML.safe_to_string()

    refute render(lv) =~ "другий.pdf"
    assert Journal.current_version(task_id) == version
  end
end
