# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test.
defmodule SponteWeb.TaskLiveTest do
  use SponteWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Sponte.AccountsFixtures

  alias Sponte.{Accounts, Coordination, Journal}
  alias Sponte.Accounts.Scope

  setup :register_and_log_in_user

  defp scope_of(user), do: Scope.for_user(user)

  defp v(task_id), do: Journal.current_version(task_id)

  defp create_task!(user, attrs \\ %{}) do
    {:ok, [created, _]} =
      Coordination.create_task(scope_of(user), Map.merge(%{title: "Задача"}, attrs))

    created.task_id
  end

  defp step_in!(user, task_id) do
    {:ok, _} = Coordination.step_in(scope_of(user), task_id, v(task_id))
    :ok
  end

  defp complete!(user, task_id) do
    {:ok, _} = Coordination.complete_task(scope_of(user), task_id, v(task_id))
    :ok
  end

  defp invite!(inviter, task_id, invitee, context \\ nil) do
    {:ok, _} = Coordination.invite(scope_of(inviter), task_id, v(task_id), invitee.id, context)
    :ok
  end

  describe "просмотр (база 003)" do
    test "заглушка задачи: состояние, заголовок, картина, описание, кто в задаче", %{
      conn: conn,
      user: user
    } do
      worker = user_fixture()
      {:ok, worker} = Accounts.update_user_name(worker, %{name: "Олена"})

      {:ok, [created, _]} =
        Coordination.create_task(scope_of(user), %{
          title: "Розширення сайту опитувань",
          description: "Додати блок порівняння періодів."
        })

      task_id = created.task_id
      step_in!(worker, task_id)

      {:ok, _} =
        Coordination.declare_waiting(scope_of(worker), task_id, v(task_id), %{
          on: "external",
          description: "відповіді вендора"
        })

      {:ok, lv, html} = live(conn, ~p"/tasks/#{task_id}")

      assert html =~ "Розширення сайту опитувань"
      assert html =~ "Додати блок порівняння періодів."
      assert html =~ "Хто в задачі"
      # the only active waits → the task stands, reasons visible
      assert html =~ "стоїть — причини видно"
      assert has_element?(lv, ".p-role", "чекає: відповіді вендора · від сьогодні")
      assert has_element?(lv, ".p-name", "Олена")
      # the requester is watching
      assert has_element?(lv, ".p-role", "спостерігає")
      assert has_element?(lv, ".back", "← Моя дошка")

      refute_borrowed_classes(render(lv))
    end

    test "живое обновление страницы задачи", %{conn: conn, user: user} do
      worker = user_fixture()
      task_id = create_task!(user, %{title: "Жива задача"})

      {:ok, lv, html} = live(conn, ~p"/tasks/#{task_id}")
      assert html =~ "активних учасників немає"

      step_in!(worker, task_id)

      html = render(lv)
      assert html =~ "1 працює"
      # the history caught the newcomer without any viewer action
      assert has_element?(lv, "#history li", "входить у задачу")

      refute_borrowed_classes(render(lv))
    end

    test "несуществующий или кривой id ведёт на доску", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, ~p"/tasks/not-a-uuid")

      assert {:error, {:live_redirect, %{to: "/"}}} =
               live(conn, ~p"/tasks/#{Journal.new_id()}")
    end
  end

  describe "действия участника" do
    test "полный цикл ожидания: объявил → строка и роль → дождался", %{conn: conn, user: user} do
      task_id = create_task!(user)
      step_in!(user, task_id)

      {:ok, lv, html} = live(conn, ~p"/tasks/#{task_id}")
      assert html =~ "Скажу, чого чекаю…"

      lv |> element("button", "Скажу, чого чекаю…") |> render_click()

      html =
        lv
        |> form(".waitform")
        |> render_submit(%{what: "відповіді бухгалтерії"})

      assert html =~ "Очікування видно всім учасникам"
      assert has_element?(lv, "#history li", "оголошуєте очікування: відповіді бухгалтерії")
      assert has_element?(lv, ".p-role", "чекає: відповіді бухгалтерії")
      assert has_element?(lv, "button", "Дочекався: відповіді бухгалтерії")
      refute has_element?(lv, "button", "Завершити задачу")

      html = lv |> element("button", "Дочекався:") |> render_click()

      assert html =~ "Очікування закрито — ви знову працюєте"
      assert has_element?(lv, "#history li", "закриваєте очікування")
      assert has_element?(lv, "button", "Завершити задачу")
      assert has_element?(lv, "button", "Скажу, чого чекаю…")

      refute_borrowed_classes(render(lv))
    end

    test "ожидание на человека: выбор пишет on/ref, бейдж у ожидаемого", %{
      conn: conn,
      user: user
    } do
      colleague = user_fixture()
      task_id = create_task!(user)
      step_in!(user, task_id)
      step_in!(colleague, task_id)

      # the awaited colleague's board is open in another session
      colleague_conn = build_conn() |> log_in_user(colleague)
      {:ok, colleague_board, board_html} = live(colleague_conn, ~p"/")
      refute board_html =~ "чекає на вас"

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")
      lv |> element("button", "Скажу, чого чекаю…") |> render_click()

      lv
      |> form(".waitform")
      |> render_submit(%{what: "перевірити підписи", ref: colleague.id})

      assert has_element?(lv, ".p-role", "чекає: перевірити підписи")

      # the wait is on a person — the badge lights up on real data
      user_name = SponteWeb.Vocabulary.display_name(user)
      assert render(colleague_board) =~ "#{user_name} чекає на вас"

      refute_borrowed_classes(render(lv))
    end

    test "моя часть закончена: стал наблюдателем, кнопки исчезли", %{conn: conn, user: user} do
      task_id = create_task!(user)
      step_in!(user, task_id)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")

      html = lv |> element("button", "Моя частина закінчена") |> render_click()

      assert html =~ "Ваша частина закінчена. Ви залишились спостерігачем"
      assert has_element?(lv, "#history li", "залишаєтесь спостерігачем")
      assert has_element?(lv, ".p-role", "спостерігає")
      # only the comment button is left for an observer
      refute has_element?(lv, "button", "Скажу, чого чекаю…")
      refute has_element?(lv, "button", "Моя частина закінчена")
      refute has_element?(lv, "button", "Завершити задачу")
      assert has_element?(lv, "button", "Прокоментувати…")

      refute_borrowed_classes(render(lv))
    end

    test "завершение: панель сменилась на «Перевідкрити…»", %{conn: conn, user: user} do
      task_id = create_task!(user)
      step_in!(user, task_id)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")

      html = lv |> element("button", "Завершити задачу") |> render_click()

      assert html =~ "Задачу завершено. Решта учасників це побачать"
      assert html =~ "завершена"
      assert has_element?(lv, "#history li", "завершуєте задачу")
      assert has_element?(lv, "button", "Перевідкрити…")
      refute has_element?(lv, "button", "Завершити задачу")

      refute_borrowed_classes(render(lv))
    end

    test "переоткрытие: причина обязательна, автор не становится активным", %{
      conn: conn,
      user: user
    } do
      worker = user_fixture()
      # the viewer is the requester — an observer
      task_id = create_task!(user)
      step_in!(worker, task_id)
      complete!(worker, task_id)

      {:ok, lv, html} = live(conn, ~p"/tasks/#{task_id}")
      assert html =~ "завершена"

      lv |> element("button", "Перевідкрити…") |> render_click()

      # a blank reason is refused, the task stays completed
      html = lv |> form(".waitform") |> render_submit(%{reason: "   "})
      assert has_element?(lv, "#toast-error", "Причина — обов'язкова")
      assert html =~ "завершена"

      html = lv |> form(".waitform") |> render_submit(%{reason: "замовник просить ще"})

      assert html =~ "Задачу перевідкрито. Ви не стали активним учасником автоматично"
      assert has_element?(lv, "#history li", "перевідкриваєте задачу: замовник просить ще")
      refute render(lv) =~ "tv-state done"
      # decision #3: the reopener stayed an observer — no active-only buttons
      assert has_element?(lv, ".p-role", "спостерігає")
      refute has_element?(lv, "button", "Завершити задачу")
      refute has_element?(lv, "button", "Моя частина закінчена")

      refute_borrowed_classes(render(lv))
    end

    test "завершение при жёсткой связи с невидимой задачей: заглушка без заголовка, человеческий flash",
         %{
           conn: conn,
           user: user
         } do
      other = user_fixture()
      task_id = create_task!(user, %{title: "Залежна задача"})
      step_in!(user, task_id)
      required_id = create_task!(other, %{title: "Закрите погодження"})

      {:ok, _} =
        Coordination.link_tasks(
          scope_of(user),
          task_id,
          v(task_id),
          required_id,
          "hard",
          "needs_other"
        )

      {:ok, lv, html} = live(conn, ~p"/tasks/#{task_id}")

      # the other end is invisible: the fact of the link shows without
      # the title, the name never reaches the HTML (docs/visibility.md)
      assert html =~ "Не завершити, поки не готова задача, до якої ви не причетні"
      refute html =~ "Закрите погодження"
      refute has_element?(lv, "#links a[href='/tasks/#{required_id}']")

      # the ban still works honestly — and names nothing either
      html = lv |> element("button", "Завершити задачу") |> render_click()

      assert html =~ "Поки що завершити не вийде"
      refute html =~ "Закрите погодження"
      refute html =~ "tv-state done"
      # the task is still open, the panel is intact
      assert has_element?(lv, "button", "Завершити задачу")

      refute_borrowed_classes(render(lv))
    end
  end

  describe "связи" do
    test "мягкая и жёсткая связь в обе стороны, ссылка на связанную задачу", %{
      conn: conn,
      user: user
    } do
      task_id = create_task!(user, %{title: "Головна задача"})
      step_in!(user, task_id)
      soft_id = create_task!(user, %{title: "Опитування користувачів"})
      hard_id = create_task!(user, %{title: "MVP дашборда"})

      {:ok, _} =
        Coordination.link_tasks(
          scope_of(user),
          task_id,
          v(task_id),
          soft_id,
          "soft",
          "needs_other"
        )

      {:ok, _} =
        Coordination.link_tasks(
          scope_of(user),
          task_id,
          v(task_id),
          hard_id,
          "hard",
          "needed_by_other"
        )

      {:ok, lv, html} = live(conn, ~p"/tasks/#{task_id}")

      assert has_element?(lv, "#links h3", "Зв'язки")
      assert html =~ "Тут знадобиться результат:"
      assert html =~ "Ця задача потрібна для:"
      assert has_element?(lv, "#links a[href='/tasks/#{soft_id}']", "Опитування користувачів")
      assert has_element?(lv, "#links a[href='/tasks/#{hard_id}']", "MVP дашборда")

      # the other side sees the mirrored phrases
      {:ok, _lv, html} = live(conn, ~p"/tasks/#{hard_id}")
      assert html =~ "Не завершити, поки не готова:"

      refute_borrowed_classes(render(lv))
    end
  end

  describe "история: правки и скрытия" do
    test "revised: последний текст с пометкой, без дублирования", %{conn: conn, user: user} do
      task_id = create_task!(user)
      step_in!(user, task_id)

      {:ok, [comment]} =
        Coordination.comment(scope_of(user), task_id, v(task_id), "чорновий текст")

      {:ok, _} =
        Coordination.revise_content(
          scope_of(user),
          task_id,
          v(task_id),
          comment.event_id,
          "чистовий текст"
        )

      {:ok, _lv, html} = live(conn, ~p"/tasks/#{task_id}")

      assert html =~ "чистовий текст"
      assert html =~ "(змінено)"
      refute html =~ "чорновий текст"
      # the revision is its own row and repeats no text
      assert html =~ "виправляєте свій запис"
      assert length(String.split(html, "чистовий текст")) == 2

      refute_borrowed_classes(html)
    end

    test "redacted: текст не попадает в HTML никогда", %{conn: conn, user: user} do
      task_id = create_task!(user)
      step_in!(user, task_id)

      {:ok, [secret]} =
        Coordination.comment(scope_of(user), task_id, v(task_id), "пароль до бази: qwerty123")

      {:ok, _} =
        Coordination.redact_content(
          scope_of(user),
          task_id,
          v(task_id),
          secret.event_id,
          "секрет у тексті"
        )

      {:ok, _lv, html} = live(conn, ~p"/tasks/#{task_id}")

      refute html =~ "qwerty123"
      refute html =~ "пароль до бази"
      assert html =~ "приховано"
      assert html =~ "секрет у тексті"
      assert html =~ "приховуєте свій запис"

      refute_borrowed_classes(html)
    end
  end

  describe "наблюдатель и посторонний" do
    test "наблюдатель открытой задачи: только комментарий и приглашение", %{
      conn: conn,
      user: user
    } do
      worker = user_fixture()
      # the viewer is the requester — an observer since creation
      task_id = create_task!(user, %{title: "Чужа робота"})
      step_in!(worker, task_id)

      {:ok, lv, html} = live(conn, ~p"/tasks/#{task_id}")

      assert html =~ "Чужа робота"
      assert html =~ "Що відбувалося"
      assert has_element?(lv, "button", "Прокоментувати…")
      assert has_element?(lv, "button", "Запросити…")
      # since 012 the observer can also step in — but not watch twice
      assert has_element?(lv, "button", "Увійти в задачу")
      refute has_element?(lv, "button", "Спостерігати")
      refute has_element?(lv, "button", "Скажу, чого чекаю…")
      refute has_element?(lv, "button", "Моя частина закінчена")
      refute has_element?(lv, "button", "Завершити задачу")
      refute has_element?(lv, "button", "Перевідкрити…")

      refute_borrowed_classes(render(lv))
    end

    test "наблюдатель завершённой: переоткрыть, комментировать, пригласить", %{
      conn: conn,
      user: user
    } do
      worker = user_fixture()
      task_id = create_task!(user)
      step_in!(worker, task_id)
      complete!(worker, task_id)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")

      assert has_element?(lv, "button", "Перевідкрити…")
      assert has_element?(lv, "button", "Прокоментувати…")
      assert has_element?(lv, "button", "Запросити…")
      refute has_element?(lv, "button", "Завершити задачу")
      refute has_element?(lv, "button", "Моя частина закінчена")

      refute_borrowed_classes(render(lv))
    end

    test "непричастный страницы не видит; отклонивший приглашение видит, но действий нет", %{
      conn: conn,
      user: user
    } do
      author = user_fixture()
      worker = user_fixture()
      task_id = create_task!(author, %{title: "Стороння задача"})
      step_in!(worker, task_id)

      # an outsider gets the same answer a missing task gives
      assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, ~p"/tasks/#{task_id}")

      # a declined invitation is involvement: they were called, they
      # know of the task — the page opens, with no participant actions
      invite!(author, task_id, user)
      [inv] = Sponte.Board.for_user(scope_of(user)).invited
      {:ok, _} = Coordination.decline_invitation(scope_of(user), inv.invitation_id, v(task_id))
      complete!(worker, task_id)

      {:ok, lv, html} = live(conn, ~p"/tasks/#{task_id}")

      assert html =~ "Стороння задача"
      assert html =~ "Що відбувалося"
      refute has_element?(lv, ".actions button")

      refute_borrowed_classes(render(lv))
    end
  end

  describe "файлы (021)" do
    defp attach_via_form!(lv, name, content) do
      lv |> element("button", "Прикріпити файл…") |> render_click()

      input =
        file_input(lv, "form[phx-submit=attach]", :file, [
          %{name: name, content: content, type: "application/pdf"}
        ])

      render_upload(input, name)
      lv |> form("form[phx-submit=attach]") |> render_submit()
    end

    test "наблюдатель-заказчик прикрепляет; блок файлов, ссылка на скачивание, история", %{
      conn: conn,
      user: user
    } do
      # the viewer created the task — the requester-observer scenario
      task_id = create_task!(user, %{title: "Запит із документами"})

      {:ok, lv, html} = live(conn, ~p"/tasks/#{task_id}")
      refute html =~ "id=\"files\""

      attach_via_form!(lv, "кошторис.pdf", "PDF-вміст")

      html = render(lv)
      assert html =~ "Файли"
      assert html =~ "кошторис.pdf"
      # the size, in the viewer's vocabulary ("PDF-вміст" is 14 bytes)
      assert html =~ "14 Б"
      assert has_element?(lv, "#history li", "прикріплюєте файл: «кошторис.pdf»")

      events = Journal.task_events(task_id)
      attach = Enum.find(events, &(&1.type == "file_attached"))

      assert has_element?(
               lv,
               "#files a[href='/tasks/#{task_id}/files/#{attach.payload["attachment_id"]}']"
             )

      refute_borrowed_classes(render(lv))
    end

    test "убрать может прикрепивший: файл уходит из блока, имя остаётся в истории", %{
      conn: conn,
      user: user
    } do
      task_id = create_task!(user)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")
      attach_via_form!(lv, "чернетка.pdf", "вміст")

      lv |> element("button", "Прибрати файл") |> render_click()

      html = render(lv)
      refute html =~ "id=\"files\""
      assert has_element?(lv, "#history li", "прибираєте файл «чернетка.pdf»")

      refute_borrowed_classes(render(lv))
    end

    test "у чужого файла кнопки удаления нет", %{conn: conn, user: user} do
      author = user_fixture()
      task_id = create_task!(author)

      {:ok, _} =
        Coordination.attach_file(scope_of(author), task_id, v(task_id), %{
          filename: "чужий.pdf",
          content_type: nil,
          source_path: tmp_upload!("х")
        })

      {:ok, _} = Coordination.observe(scope_of(user), task_id, v(task_id))
      {:ok, lv, html} = live(conn, ~p"/tasks/#{task_id}")

      assert html =~ "чужий.pdf"
      refute has_element?(lv, "button", "Прибрати файл")

      refute_borrowed_classes(render(lv))
    end

    test "redaction файла скрывает имя в истории и в блоке", %{conn: conn, user: user} do
      task_id = create_task!(user)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")
      attach_via_form!(lv, "оффер_Іванову.pdf", "вміст")

      attach = Enum.find(Journal.task_events(task_id), &(&1.type == "file_attached"))

      {:ok, _} =
        Coordination.redact_content(
          scope_of(user),
          task_id,
          v(task_id),
          attach.event_id,
          "назва файлу — витік"
        )

      html = render(lv)
      refute html =~ "оффер_Іванову.pdf"
      refute html =~ "id=\"files\""
      assert html =~ "приховано"
      assert html =~ "назва файлу — витік"

      refute_borrowed_classes(render(lv))
    end

    defp tmp_upload!(content) do
      path = Path.join(System.tmp_dir!(), "sponte-lv-#{System.unique_integer([:positive])}")
      File.write!(path, content)
      on_exit(fn -> File.rm(path) end)
      path
    end
  end

  describe "видимость (020)" do
    test "невидимая задача неотличима от несуществующей", %{conn: conn} do
      author = user_fixture()
      hidden = create_task!(author, %{title: "Секретна"})
      missing = Journal.new_id()

      hidden_answer = live(conn, ~p"/tasks/#{hidden}")
      missing_answer = live(conn, ~p"/tasks/#{missing}")

      # the same answer to the byte: "no access" would confirm existence
      assert hidden_answer == missing_answer
      assert {:error, {:live_redirect, %{to: "/"}}} = hidden_answer
    end

    test "круг видимости на странице: бывший и отклонивший приглашение", %{
      conn: conn,
      user: user
    } do
      former = user_fixture()
      {:ok, former} = Accounts.update_user_name(former, %{name: "Соломія"})
      declined = user_fixture()
      {:ok, declined} = Accounts.update_user_name(declined, %{name: "Тарас"})

      task_id = create_task!(user)
      step_in!(former, task_id)
      {:ok, _} = Coordination.my_part_done(scope_of(former), task_id, v(task_id), leave: true)

      invite!(user, task_id, declined)
      [inv] = Sponte.Board.for_user(scope_of(declined)).invited

      {:ok, _} =
        Coordination.decline_invitation(scope_of(declined), inv.invitation_id, v(task_id))

      {:ok, lv, html} = live(conn, ~p"/tasks/#{task_id}")

      assert html =~ "Задачу також бачать"
      assert has_element?(lv, "#circle .p-name", "Соломія")
      assert has_element?(lv, "#circle .p-role", "вже не в задачі")
      assert has_element?(lv, "#circle .p-name", "Тарас")
      assert has_element?(lv, "#circle .p-role", "запрошення відхилено")

      refute_borrowed_classes(render(lv))
    end
  end

  describe "оценка завершения (017)" do
    defp short(date), do: SponteWeb.Vocabulary.short_date(date)

    test "полный путь: объявил → видна с давностью → сдвинул → вышел — прогноз погас", %{
      conn: conn,
      user: user
    } do
      author = user_fixture()
      task_id = create_task!(author, %{title: "Оцінювана"})
      step_in!(user, task_id)

      first = Date.add(Date.utc_today(), 5)
      revised = Date.add(Date.utc_today(), 12)

      {:ok, lv, html} = live(conn, ~p"/tasks/#{task_id}")
      refute html =~ "tv-forecast"

      lv |> element("button", "Думаю, встигну до…") |> render_click()

      html =
        lv |> form("form[phx-submit=estimate]") |> render_submit(%{date: Date.to_iso8601(first)})

      # the estimate row with its visible age, the forecast line, the history row
      assert html =~ "розраховує встигнути до #{short(first)}"
      assert html =~ "сказано сьогодні"
      assert html =~ "1 розраховує закінчити свою частину до #{short(first)}"
      assert has_element?(lv, "#history li", "розраховуєте встигнути до #{short(first)}")

      # hit a snag — move the date; history keeps both
      lv |> element("button[phx-click=estimate-open]") |> render_click()

      html =
        lv
        |> form("form[phx-submit=estimate]")
        |> render_submit(%{date: Date.to_iso8601(revised)})

      assert html =~ "розраховує встигнути до #{short(revised)}"
      assert has_element?(lv, "#history li", "розраховуєте встигнути до #{short(first)}")
      assert has_element?(lv, "#history li", "розраховуєте встигнути до #{short(revised)}")

      # "my part is done" extinguishes the estimate with no extra event
      html = lv |> element("button", "Моя частина закінчена") |> render_click()
      refute html =~ "tv-forecast"
      refute html =~ "розраховує встигнути"
      assert Enum.count(Journal.task_events(task_id), &(&1.type == "estimated")) == 2

      refute_borrowed_classes(render(lv))
    end

    test "«больше не знаю» снимает оценку", %{conn: conn, user: user} do
      author = user_fixture()
      task_id = create_task!(author)
      step_in!(user, task_id)

      {:ok, _} =
        Coordination.estimate(
          scope_of(user),
          task_id,
          Journal.current_version(task_id),
          Date.add(Date.utc_today(), 4)
        )

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")
      lv |> element("button[phx-click=estimate-open]") |> render_click()
      html = lv |> element("button", "Більше не знаю") |> render_click()

      refute html =~ "tv-forecast"
      assert has_element?(lv, "#history li", "більше не називаєте дату")

      refute_borrowed_classes(render(lv))
    end

    test "прошедшая дата — мягкий отказ фразой словаря", %{conn: conn, user: user} do
      author = user_fixture()
      task_id = create_task!(author)
      step_in!(user, task_id)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")
      lv |> element("button", "Думаю, встигну до…") |> render_click()

      html =
        lv
        |> form("form[phx-submit=estimate]")
        |> render_submit(%{date: Date.to_iso8601(Date.add(Date.utc_today(), -2))})

      assert html =~ "Цей день уже позаду — назвіть день попереду."
      refute html =~ "розраховує встигнути"

      refute_borrowed_classes(render(lv))
    end

    test "наблюдатель формы оценки не видит", %{conn: conn, user: user} do
      # the viewer created the task — an observer
      task_id = create_task!(user)
      worker = user_fixture()
      step_in!(worker, task_id)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")
      refute has_element?(lv, "button", "Думаю, встигну до…")

      refute_borrowed_classes(render(lv))
    end

    test "второй зритель видит прогноз без перезагрузки", %{conn: conn, user: user} do
      author = user_fixture()
      task_id = create_task!(author)
      step_in!(user, task_id)

      viewer = user_fixture()
      {:ok, _} = Coordination.observe(scope_of(viewer), task_id, v(task_id))
      viewer_conn = build_conn() |> log_in_user(viewer)
      {:ok, viewer_lv, viewer_html} = live(viewer_conn, ~p"/tasks/#{task_id}")
      refute viewer_html =~ "tv-forecast"

      date = Date.add(Date.utc_today(), 7)
      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")
      lv |> element("button", "Думаю, встигну до…") |> render_click()
      lv |> form("form[phx-submit=estimate]") |> render_submit(%{date: Date.to_iso8601(date)})

      html = render(viewer_lv)
      assert html =~ "1 розраховує закінчити свою частину до #{short(date)}"

      refute_borrowed_classes(render(lv))
    end
  end

  describe "связи из UI (015)" do
    defp link_via_form!(lv, other_task_id, how) do
      lv |> element("button", "Пов'язати…") |> render_click()
      lv |> form("form[phx-submit=link]") |> render_submit(%{other: other_task_id, how: how})
    end

    test "семантика №4 кликабельна: связать hard → запрет → завершить требуемую → завершить зависимую",
         %{conn: conn, user: user} do
      dependent = create_task!(user, %{title: "Залежна"})
      required = create_task!(user, %{title: "Потрібна"})
      step_in!(user, dependent)
      step_in!(user, required)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{dependent}")
      link_via_form!(lv, required, "hard_needs")

      assert has_element?(lv, "#links", "Не завершити, поки не готова:")
      assert has_element?(lv, "#links", "Потрібна")
      assert has_element?(lv, "#history li", "пов'язуєте задачу з «Потрібна»")

      # the one and only ban of the whole system, as a human phrase
      html = lv |> element("button", "Завершити задачу") |> render_click()
      assert html =~ "Поки що завершити не вийде"
      # the task stayed open
      assert has_element?(lv, "button", "Завершити задачу")

      # finish the required one — the dependent unblocks
      {:ok, required_lv, required_html} = live(conn, ~p"/tasks/#{required}")
      assert required_html =~ "Ця задача потрібна для:"
      required_lv |> element("button", "Завершити задачу") |> render_click()

      html = lv |> element("button", "Завершити задачу") |> render_click()
      assert html =~ "Задачу завершено"

      refute_borrowed_classes(render(lv))
    end

    test "кандидаты: без текущей, уже связанной и архивной", %{conn: conn, user: user} do
      current = create_task!(user, %{title: "Поточна"})
      linked = create_task!(user, %{title: "Вже пов'язана"})
      _fresh = create_task!(user, %{title: "Вільна"})
      archived = create_task!(user, %{title: "Архівна"})
      step_in!(user, current)
      step_in!(user, archived)

      {:ok, _} =
        Coordination.link_tasks(
          scope_of(user),
          current,
          v(current),
          linked,
          "soft",
          "needs_other"
        )

      complete!(user, archived)
      {:ok, _} = Coordination.archive_task(scope_of(user), archived, v(archived))

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{current}")
      lv |> element("button", "Пов'язати…") |> render_click()

      assert has_element?(lv, "form[phx-submit=link] option", "Вільна")
      refute has_element?(lv, "form[phx-submit=link] option", "Поточна")
      refute has_element?(lv, "form[phx-submit=link] option", "Вже пов'язана")
      refute has_element?(lv, "form[phx-submit=link] option", "Архівна")

      refute_borrowed_classes(render(lv))
    end

    test "разрыв связи: тихая кнопка, исчезает с обеих сторон", %{conn: conn, user: user} do
      one = create_task!(user, %{title: "Одна"})
      other = create_task!(user, %{title: "Інша"})
      step_in!(user, one)

      {:ok, _} =
        Coordination.link_tasks(scope_of(user), one, v(one), other, "soft", "needs_other")

      # the other side is open in a second session; the viewer observes
      # both tasks, so both titles are visible to them
      other_viewer = user_fixture()
      {:ok, _} = Coordination.observe(scope_of(other_viewer), one, v(one))
      {:ok, _} = Coordination.observe(scope_of(other_viewer), other, v(other))
      other_conn = build_conn() |> log_in_user(other_viewer)
      {:ok, other_lv, other_html} = live(other_conn, ~p"/tasks/#{other}")
      assert other_html =~ "Одна"

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{one}")
      lv |> element("button", "Прибрати зв'язок") |> render_click()

      refute has_element?(lv, "#links")
      assert has_element?(lv, "#history li", "прибираєте зв'язок")
      refute render(other_lv) =~ "Тут знадобиться результат:"

      refute_borrowed_classes(render(lv))
    end

    test "обратная сторона и граф видят новую связь без перезагрузки", %{conn: conn, user: user} do
      one = create_task!(user, %{title: "Перша"})
      other = create_task!(user, %{title: "Друга"})
      step_in!(user, one)

      viewer = user_fixture()
      {:ok, _} = Coordination.observe(scope_of(viewer), one, v(one))
      {:ok, _} = Coordination.observe(scope_of(viewer), other, v(other))
      other_conn = build_conn() |> log_in_user(viewer)
      {:ok, other_lv, _} = live(other_conn, ~p"/tasks/#{other}")
      graph_conn = build_conn() |> log_in_user(viewer)
      {:ok, graph_lv, graph_html} = live(graph_conn, ~p"/overview/graph")
      refute graph_html =~ "graph-linked"

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{one}")
      link_via_form!(lv, other, "soft_needed")

      assert render(other_lv) =~ "Тут знадобиться результат:"
      assert render(graph_lv) =~ "graph-linked"

      refute_borrowed_classes(render(lv))
    end

    test "не-участник (отклонивший приглашение) кнопок связи не видит", %{conn: conn, user: user} do
      author = user_fixture()
      one = create_task!(author, %{title: "Чужа"})
      other = create_task!(author, %{title: "Теж чужа"})

      {:ok, _} =
        Coordination.link_tasks(scope_of(author), one, v(one), other, "soft", "needs_other")

      # involvement without participation: invited and declined
      invite!(author, one, user)
      [inv] = Sponte.Board.for_user(scope_of(user)).invited
      {:ok, _} = Coordination.decline_invitation(scope_of(user), inv.invitation_id, v(one))

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{one}")

      refute has_element?(lv, "button", "Пов'язати…")
      refute has_element?(lv, "button", "Прибрати зв'язок")

      refute_borrowed_classes(render(lv))
    end
  end

  describe "правка названия и описания (014)" do
    test "активный участник правит описание: событие, текст, история", %{conn: conn, user: user} do
      author = user_fixture()

      {:ok, [created, _]} =
        Coordination.create_task(scope_of(author), %{
          title: "Прайс для дилерів",
          description: "Старий опис"
        })

      task_id = created.task_id
      step_in!(user, task_id)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")

      lv |> element("p.tv-desc button", "Правити") |> render_click()

      html =
        lv
        |> form("form[phx-submit=edit-description]")
        |> render_submit(%{description: "Новий, точніший опис"})

      assert html =~ "Новий, точніший опис"
      refute html =~ "Старий опис"
      assert has_element?(lv, "#history li", "оновлюєте опис")

      assert Enum.any?(
               Journal.task_events(task_id),
               &(&1.type == "description_changed" and
                   &1.payload["description"] == "Новий, точніший опис")
             )

      refute_borrowed_classes(render(lv))
    end

    test "автор-наблюдатель правит название; пустое не отправляется", %{conn: conn, user: user} do
      task_id = create_task!(user, %{title: "Чорнова назва"})

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")

      lv |> element("h1 button", "Правити") |> render_click()

      # a blank title is refused without touching the journal
      version = Journal.current_version(task_id)
      lv |> form("form[phx-submit=edit-title]") |> render_submit(%{title: "   "})
      assert Journal.current_version(task_id) == version

      html =
        lv |> form("form[phx-submit=edit-title]") |> render_submit(%{title: "Точна назва"})

      assert html =~ "Точна назва"
      assert has_element?(lv, "#history li", "змінюєте назву: «Точна назва»")

      refute_borrowed_classes(render(lv))
    end

    test "описание можно очистить; правка без изменений не пишет событий", %{
      conn: conn,
      user: user
    } do
      {:ok, [created, _]} =
        Coordination.create_task(scope_of(user), %{title: "Задача", description: "Зайвий опис"})

      task_id = created.task_id

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")

      # no-change submit: form closes, no event
      lv |> element("p.tv-desc button", "Правити") |> render_click()
      version = Journal.current_version(task_id)

      lv
      |> form("form[phx-submit=edit-description]")
      |> render_submit(%{description: "Зайвий опис"})

      assert Journal.current_version(task_id) == version
      refute has_element?(lv, "form[phx-submit=edit-description]")

      # clearing is a refinement by subtraction
      lv |> element("p.tv-desc button", "Правити") |> render_click()

      html =
        lv |> form("form[phx-submit=edit-description]") |> render_submit(%{description: "  "})

      refute html =~ "Зайвий опис"
      assert has_element?(lv, "button", "Додати опис…")

      refute_borrowed_classes(render(lv))
    end

    test "посторонний страницы не видит; наблюдатель-не-автор кнопок правки не видит; путь закрыт в Coordination",
         %{
           conn: conn,
           user: user
         } do
      author = user_fixture()
      task_id = create_task!(author, %{title: "Чужа задача"})

      # an outsider does not even reach the page
      assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, ~p"/tasks/#{task_id}")

      # a non-author observer reaches it but sees no edit buttons
      {:ok, _} = Coordination.observe(scope_of(user), task_id, v(task_id))
      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")
      refute has_element?(lv, "button", "Правити")
      refute has_element?(lv, "button", "Додати опис…")

      # the command layer refuses regardless of the UI
      assert {:error, :not_allowed} =
               Coordination.change_title(scope_of(user), task_id, v(task_id), "Нова")

      assert {:error, :not_allowed} =
               Coordination.change_description(scope_of(user), task_id, v(task_id), "Новий")

      refute_borrowed_classes(render(lv))
    end

    test "второй зритель видит новое название без перезагрузки", %{conn: conn, user: user} do
      viewer = user_fixture()
      task_id = create_task!(user, %{title: "Було так"})

      {:ok, _} = Coordination.observe(scope_of(viewer), task_id, v(task_id))
      viewer_conn = build_conn() |> log_in_user(viewer)
      {:ok, viewer_lv, viewer_html} = live(viewer_conn, ~p"/tasks/#{task_id}")
      assert viewer_html =~ "Було так"

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")
      lv |> element("h1 button", "Правити") |> render_click()
      lv |> form("form[phx-submit=edit-title]") |> render_submit(%{title: "Стало інакше"})

      html = render(viewer_lv)
      assert html =~ "Стало інакше"
      refute html =~ "Було так"

      refute_borrowed_classes(render(lv))
    end
  end

  describe "вход и наблюдение (012)" do
    defp my_board(user), do: Sponte.Board.for_user(scope_of(user))

    test "приглашённый входит со страницы: задача в «Роблю», запись в журнале и истории", %{
      conn: conn,
      user: user
    } do
      author = user_fixture()
      task_id = create_task!(author, %{title: "Відкрита задача"})
      # the invitation is what makes the task visible; stepping in from
      # the page instead of answering it is voluntary entry (012)
      invite!(author, task_id, user)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")

      assert has_element?(lv, "button", "Увійти в задачу")
      assert has_element?(lv, "button", "Спостерігати")

      html = lv |> element("button", "Увійти в задачу") |> render_click()

      assert html =~ "Ви увійшли — задача в зоні «Роблю»"
      assert has_element?(lv, "#history li", "входите у задачу")
      assert [%{task: %{task_id: ^task_id}}] = my_board(user).doing

      events = Journal.task_events(task_id)

      assert Enum.count(events, &(&1.type == "participation_joined" and &1.actor_id == user.id)) ==
               1

      # after entering, both buttons are gone
      refute has_element?(lv, "button", "Увійти в задачу")
      refute has_element?(lv, "button", "Спостерігати")

      refute_borrowed_classes(render(lv))
    end

    test "наблюдатель входит: одна запись участия, роль active", %{conn: conn, user: user} do
      # the viewer created the task — an observer since then
      task_id = create_task!(user)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")
      lv |> element("button", "Увійти в задачу") |> render_click()

      assert [%{task: %{task_id: ^task_id}}] = my_board(user).doing
      assert my_board(user).observing == []

      # role_changed in the journal, not a second join
      assert Enum.count(
               Journal.task_events(task_id),
               &(&1.type == "participation_joined" and &1.actor_id == user.id)
             ) == 1

      assert Enum.any?(
               Journal.task_events(task_id),
               &(&1.type == "role_changed" and &1.payload["to"] == "active")
             )

      refute_borrowed_classes(render(lv))
    end

    test "бывший участник входит повторно", %{conn: conn, user: user} do
      author = user_fixture()
      task_id = create_task!(author)
      step_in!(user, task_id)

      {:ok, _} =
        Coordination.my_part_done(scope_of(user), task_id, Journal.current_version(task_id),
          leave: true
        )

      assert my_board(user).doing == []

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")
      assert has_element?(lv, "button", "Увійти в задачу")

      lv |> element("button", "Увійти в задачу") |> render_click()
      assert [%{task: %{task_id: ^task_id}}] = my_board(user).doing

      refute_borrowed_classes(render(lv))
    end

    test "активный участник кнопок входа и наблюдения не видит", %{conn: conn, user: user} do
      author = user_fixture()
      task_id = create_task!(author)
      step_in!(user, task_id)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")

      refute has_element?(lv, "button", "Увійти в задачу")
      refute has_element?(lv, "button", "Спостерігати")

      refute_borrowed_classes(render(lv))
    end

    test "приглашённый наблюдает: задача в «Спостерігаю», роль observer", %{
      conn: conn,
      user: user
    } do
      author = user_fixture()
      task_id = create_task!(author, %{title: "Цікава задача"})
      invite!(author, task_id, user)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")
      html = lv |> element("button", "Спостерігати") |> render_click()

      assert html =~ "Ви спостерігаєте"
      assert [%{task: %{task_id: ^task_id}}] = my_board(user).observing
      assert my_board(user).doing == []

      # a watcher can still step in, but not watch twice
      assert has_element?(lv, "button", "Увійти в задачу")
      refute has_element?(lv, "button", "Спостерігати")

      refute_borrowed_classes(render(lv))
    end
  end

  describe "приглашение" do
    test "участник приглашает — карточка у приглашённого появляется live", %{
      conn: conn,
      user: user
    } do
      invitee = user_fixture()
      {:ok, invitee} = Accounts.update_user_name(invitee, %{name: "Дмитро"})
      task_id = create_task!(user, %{title: "Запуск асистента"})
      step_in!(user, task_id)

      # the invitee's board is already open in another session
      invitee_conn = build_conn() |> log_in_user(invitee)
      {:ok, invitee_board, board_html} = live(invitee_conn, ~p"/")
      assert board_html =~ "Нових запрошень немає"

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")

      lv |> element("button", "Запросити…") |> render_click()

      lv
      |> form(".waitform")
      |> render_submit(%{invitee: invitee.id, context: "Потрібен твій погляд на архітектуру"})

      assert has_element?(lv, "#history li", "запрошуєте Дмитро")
      # the form gave way to the button row again
      assert has_element?(lv, "button", "Запросити…")

      # the invitee's board caught the invitation without any action
      board_html = render(invitee_board)
      assert board_html =~ "запрошує вас у задачу"
      assert board_html =~ "Запуск асистента"
      assert board_html =~ "Потрібен твій погляд на архітектуру"

      refute_borrowed_classes(render(lv))
    end

    test "кандидаты: без участников и приглашённых; бывшие участники — можно", %{
      conn: conn,
      user: user
    } do
      colleague = user_fixture()
      pending = user_fixture()
      former = user_fixture()
      free = user_fixture()

      task_id = create_task!(user)
      step_in!(user, task_id)
      step_in!(colleague, task_id)
      invite!(user, task_id, pending)
      step_in!(former, task_id)
      {:ok, _} = Coordination.my_part_done(scope_of(former), task_id, v(task_id), leave: true)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")
      lv |> element("button", "Запросити…") |> render_click()

      assert has_element?(lv, "select[name='invitee'] option[value='#{free.id}']")
      assert has_element?(lv, "select[name='invitee'] option[value='#{former.id}']")
      refute has_element?(lv, "select[name='invitee'] option[value='#{colleague.id}']")
      refute has_element?(lv, "select[name='invitee'] option[value='#{pending.id}']")
      refute has_element?(lv, "select[name='invitee'] option[value='#{user.id}']")

      refute_borrowed_classes(render(lv))
    end
  end

  describe "комментарии" do
    test "участник комментирует — строка в истории, форма закрылась", %{conn: conn, user: user} do
      task_id = create_task!(user)
      step_in!(user, task_id)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")

      lv |> element("button", "Прокоментувати…") |> render_click()
      lv |> form(".waitform") |> render_submit(%{text: "підсумок дзвінка з вендором"})

      assert has_element?(lv, "#history li", "коментуєте: «підсумок дзвінка з вендором»")
      assert has_element?(lv, "button", "Прокоментувати…")

      refute_borrowed_classes(render(lv))
    end

    test "наблюдатель комментирует — в том числе завершённую задачу", %{conn: conn, user: user} do
      worker = user_fixture()
      # the viewer is the requester — an observer discussing the result
      task_id = create_task!(user)
      step_in!(worker, task_id)
      complete!(worker, task_id)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")

      lv |> element("button", "Прокоментувати…") |> render_click()
      lv |> form(".waitform") |> render_submit(%{text: "результат виглядає добре"})

      assert has_element?(lv, "#history li", "коментуєте: «результат виглядає добре»")

      refute_borrowed_classes(render(lv))
    end

    test "пустой комментарий не отправляется", %{conn: conn, user: user} do
      task_id = create_task!(user)
      step_in!(user, task_id)
      version = Journal.current_version(task_id)

      {:ok, lv, _html} = live(conn, ~p"/tasks/#{task_id}")

      lv |> element("button", "Прокоментувати…") |> render_click()
      lv |> form(".waitform") |> render_submit(%{text: "   "})

      refute has_element?(lv, "#history li", "коментуєте")
      # nothing was appended on the viewer's behalf
      assert Journal.current_version(task_id) == version

      refute_borrowed_classes(render(lv))
    end
  end
end
