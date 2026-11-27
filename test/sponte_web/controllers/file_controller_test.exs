# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test.
defmodule SponteWeb.FileControllerTest do
  use SponteWeb.ConnCase, async: false

  import Sponte.AccountsFixtures

  alias Sponte.Accounts.Scope
  alias Sponte.{Coordination, Journal}

  setup :register_and_log_in_user

  defp scope_of(user), do: Scope.for_user(user)

  defp v(task_id), do: Journal.current_version(task_id)

  defp create_task!(user, attrs \\ %{}) do
    {:ok, [created, _]} =
      Coordination.create_task(scope_of(user), Map.merge(%{title: "Задача"}, attrs))

    created.task_id
  end

  defp attach!(user, task_id, filename, content) do
    path = Path.join(System.tmp_dir!(), "sponte-dl-#{System.unique_integer([:positive])}")
    File.write!(path, content)
    on_exit(fn -> File.rm(path) end)

    {:ok, [event]} =
      Coordination.attach_file(scope_of(user), task_id, v(task_id), %{
        filename: filename,
        content_type: "application/pdf",
        source_path: path
      })

    event.payload["attachment_id"]
  end

  test "скачивание: строго attachment, тип из метаданных, содержимое байт-в-байт", %{
    conn: conn,
    user: user
  } do
    task_id = create_task!(user)
    attachment_id = attach!(user, task_id, "звіт.pdf", "PDF-байти")

    conn = get(conn, ~p"/tasks/#{task_id}/files/#{attachment_id}")

    assert response(conn, 200) == "PDF-байти"
    assert get_resp_header(conn, "content-type") == ["application/pdf"]
    assert [disposition] = get_resp_header(conn, "content-disposition")
    assert String.starts_with?(disposition, "attachment")
  end

  test "кавычки, юникод и CRLF в имени не ломают заголовок", %{conn: conn, user: user} do
    task_id = create_task!(user)

    evil = ~s[зві"т №3\r\nX-Injected: yes.pdf]
    attachment_id = attach!(user, task_id, evil, "вміст")

    conn = get(conn, ~p"/tasks/#{task_id}/files/#{attachment_id}")

    assert response(conn, 200) == "вміст"
    assert [disposition] = get_resp_header(conn, "content-disposition")
    assert String.starts_with?(disposition, "attachment")
    # nothing a browser or a proxy could read as a header break or an
    # unescaped quoted-string; the injected text itself is harmless
    # once it sits on one line inside the filename
    refute disposition =~ "\r"
    refute disposition =~ "\n"
    refute disposition =~ ~s[зві"т]
  end

  test "непричастный получает тот же ответ, что на несуществующий attachment_id", %{
    conn: conn,
    user: _user
  } do
    author = user_fixture()
    task_id = create_task!(author)
    attachment_id = attach!(author, task_id, "секрет.pdf", "приховано")

    hidden = get(conn, ~p"/tasks/#{task_id}/files/#{attachment_id}")
    missing = get(build_conn_as(conn), ~p"/tasks/#{task_id}/files/#{Journal.new_id()}")

    assert hidden.status == 404
    # the bodies differ only by the per-session CSRF token
    assert {hidden.status, strip_csrf(hidden.resp_body)} ==
             {missing.status, strip_csrf(missing.resp_body)}

    refute hidden.resp_body =~ "секрет"
  end

  defp strip_csrf(body),
    do: Regex.replace(~r/(csrf[-_]?token"? content="|data-csrf=")[^"]*/, body, "\\1")

  test "кривой id — тот же 404", %{conn: conn, user: user} do
    task_id = create_task!(user)
    assert get(conn, "/tasks/#{task_id}/files/not-a-uuid").status == 404
    assert get(build_conn_as(conn), "/tasks/not-a-uuid/files/#{Journal.new_id()}").status == 404
  end

  test "после удаления и после redaction — 404-паттерн", %{conn: conn, user: user} do
    task_id = create_task!(user)

    removed_id = attach!(user, task_id, "прибраний.pdf", "а")
    {:ok, _} = Coordination.remove_file(scope_of(user), task_id, v(task_id), removed_id)

    redacted_id = attach!(user, task_id, "прихований.pdf", "б")

    attach_event =
      Enum.find(
        Journal.task_events(task_id),
        &(&1.type == "file_attached" and &1.payload["attachment_id"] == redacted_id)
      )

    {:ok, _} =
      Coordination.redact_content(
        scope_of(user),
        task_id,
        v(task_id),
        attach_event.event_id,
        "ім'я — витік"
      )

    assert get(conn, ~p"/tasks/#{task_id}/files/#{removed_id}").status == 404
    assert get(build_conn_as(conn), ~p"/tasks/#{task_id}/files/#{redacted_id}").status == 404
  end

  # A fresh conn that keeps the session of the original one — get/2
  # exhausts a conn, and several requests per test need their own.
  defp build_conn_as(conn) do
    build_conn() |> Plug.Test.init_test_session(%{}) |> put_session_from(conn)
  end

  defp put_session_from(new_conn, %{private: %{plug_session: session}}) do
    Enum.reduce(session, new_conn, fn {k, v}, acc -> Plug.Conn.put_session(acc, k, v) end)
  end
end
