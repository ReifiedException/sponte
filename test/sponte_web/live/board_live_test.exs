# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test; parallel tests would
# block each other on it.
defmodule SponteWeb.BoardLiveTest do
  use SponteWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Sponte.AccountsFixtures

  alias Sponte.{Accounts, Coordination, Journal, Repo}
  alias Sponte.Accounts.Scope
  alias Sponte.Journal.InvitationProjection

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

  defp wait!(user, task_id, attrs) do
    {:ok, _} = Coordination.declare_waiting(scope_of(user), task_id, v(task_id), attrs)
    :ok
  end

  defp invite!(inviter, task_id, invitee, context \\ nil) do
    {:ok, [invited]} =
      Coordination.invite(scope_of(inviter), task_id, v(task_id), invitee.id, context)

    invited.payload["invitation_id"]
  end

  describe "создание задачи" do
    test "полный путь: форма → redirect на задачу → задача в «Наблюдаю»", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/")

      lv |> element("button", "Нова задача…") |> render_click()

      result =
        lv
        |> form(".waitform")
        |> render_submit(%{
          title: "Дашборд закупівель",
          description: "Залишки і строки поставок"
        })

      {:ok, _task_lv, html} = follow_redirect(result, conn)

      assert html =~ "Дашборд закупівель"
      assert html =~ "Залишки і строки поставок"
      # both events of the composite create landed in the journal
      assert html =~ "створюєте задачу"
      assert html =~ "починаєте спостерігати за задачею"
      # the requester watches — no active participants yet
      assert html =~ "активних учасників немає"

      {:ok, board, _html} = live(conn, ~p"/")
      assert has_element?(board, "#zone-observing", "Дашборд закупівель")
    end

    test "пустое название не создаёт ничего", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/")

      lv |> element("button", "Нова задача…") |> render_click()
      html = lv |> form(".waitform") |> render_submit(%{title: "   ", description: "щось"})

      # no redirect happened and nothing appeared on the board
      assert is_binary(html)
      assert has_element?(lv, "#zone-observing", "Ви ні за чим не спостерігаєте")

      refute_borrowed_classes(render(lv))
    end
  end

  describe "зоны доски" do
    test "пустая доска: четыре зоны и пустые состояния на языке по умолчанию (uk)", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/")

      assert html =~ "Моя дошка"
      assert html =~ "Роблю"
      assert html =~ "Чекаю"
      assert html =~ "Просять увійти"
      assert html =~ "Спостерігаю"
      assert html =~ "Зараз ви не працюєте в жодній задачі"
      assert html =~ "Оголошених очікувань немає"
      assert html =~ "Нових запрошень немає"
      assert html =~ "Ви ні за чим не спостерігаєте"
      assert html =~ "Жодних статусів. Усе, що ви бачите, виведено з дій людей."

      refute_borrowed_classes(html)
    end

    test "зоны наполняются своим содержимым", %{conn: conn, user: user} do
      requester = user_fixture()

      doing_task = create_task!(requester, %{title: "Вивантаження даних"})
      step_in!(user, doing_task)

      watched_task = create_task!(user, %{title: "Моя заявка"})

      {:ok, lv, html} = live(conn, ~p"/")

      assert has_element?(lv, "#zone-doing .sp-card", "Вивантаження даних")
      assert has_element?(lv, "#zone-observing .watchrow", "Моя заявка")
      refute html =~ "Зараз ви не працюєте в жодній задачі"
      refute html =~ "Ви ні за чим не спостерігаєте"
      assert watched_task

      refute_borrowed_classes(render(lv))
    end

    test "задача с моим ожиданием — в «Чекаю», не в «Роблю»", %{conn: conn, user: user} do
      requester = user_fixture()
      task_id = create_task!(requester, %{title: "Звіт"})
      step_in!(user, task_id)
      wait!(user, task_id, %{on: "external", description: "чекаю на доступ"})

      {:ok, lv, _html} = live(conn, ~p"/")

      refute has_element?(lv, "#zone-doing .sp-card")
      assert has_element?(lv, "#zone-waiting .waitrow", "чекаю на доступ")
      assert has_element?(lv, "#zone-waiting .waitmeta", "Звіт")

      refute_borrowed_classes(render(lv))
    end

    test "завершённая задача с моим активным участием остаётся в «Роблю»", %{
      conn: conn,
      user: user
    } do
      requester = user_fixture()
      task_id = create_task!(requester, %{title: "Закрита справа"})
      step_in!(user, task_id)
      {:ok, _} = Coordination.complete_task(scope_of(user), task_id, v(task_id))

      {:ok, lv, _html} = live(conn, ~p"/")

      assert has_element?(lv, "#zone-doing .sp-card.done", "Закрита справа")
      assert has_element?(lv, "#zone-doing .sp-card", "задачу завершено")

      refute_borrowed_classes(render(lv))
    end

    test "бейдж «чекає на вас» с именем ждущего", %{conn: conn, user: user} do
      requester = user_fixture()
      colleague = user_fixture()
      {:ok, colleague} = Accounts.update_user_name(colleague, %{name: "Оксана"})

      task_id = create_task!(requester)
      step_in!(user, task_id)
      step_in!(colleague, task_id)
      wait!(colleague, task_id, %{on: "person", ref: user.id, description: "чекаю на рев'ю"})

      {:ok, lv, _html} = live(conn, ~p"/")

      assert has_element?(lv, "#zone-doing .sp-badge", "Оксана чекає на вас")

      refute_borrowed_classes(render(lv))
    end
  end

  describe "приглашения" do
    test "принятие: карточка исчезает, задача в «Роблю», тост", %{conn: conn, user: user} do
      requester = user_fixture()
      task_id = create_task!(requester, %{title: "Дашборд закупівель"})
      invitation_id = invite!(requester, task_id, user, "Потрібен твій погляд")

      {:ok, lv, html} = live(conn, ~p"/")

      assert html =~ "запрошує вас у задачу"
      assert html =~ "«Потрібен твій погляд»"
      assert html =~ "Замовник:"

      lv |> element("#invite-#{invitation_id} button", "Увійти в задачу") |> render_click()

      refute has_element?(lv, "#invite-#{invitation_id}")
      assert has_element?(lv, "#zone-doing .sp-card", "Дашборд закупівель")
      assert render(lv) =~ "Ви увійшли — задача в зоні «Роблю»"

      refute_borrowed_classes(render(lv))
    end

    test "отклонение: карточка исчезает, тост с именем позвавшего", %{conn: conn, user: user} do
      requester = user_fixture()
      {:ok, requester} = Accounts.update_user_name(requester, %{name: "Андрій"})
      task_id = create_task!(requester)
      invitation_id = invite!(requester, task_id, user)

      {:ok, lv, _html} = live(conn, ~p"/")

      lv |> element("#invite-#{invitation_id} button", "Відхилити") |> render_click()

      refute has_element?(lv, "#invite-#{invitation_id}")
      assert render(lv) =~ "Запрошення відхилено — Андрій це побачить"
      refute has_element?(lv, "#zone-doing .sp-card")

      refute_borrowed_classes(render(lv))
    end

    test "переадресация: выбор адресата, новое приглашение, тост", %{conn: conn, user: user} do
      requester = user_fixture()
      target = user_fixture()
      {:ok, target} = Accounts.update_user_name(target, %{name: "Дмитро"})
      task_id = create_task!(requester)
      invitation_id = invite!(requester, task_id, user, "контекст переїжджає")

      {:ok, lv, _html} = live(conn, ~p"/")

      lv |> element("#invite-#{invitation_id} button", "Перенаправити") |> render_click()
      assert render(lv) =~ "Кому:"

      lv
      |> element("#invite-#{invitation_id} button[phx-value-to='#{target.id}']")
      |> render_click()

      assert render(lv) =~ "Запрошення перенаправлено: Дмитро"
      refute has_element?(lv, "#invite-#{invitation_id}")

      assert Repo.get!(InvitationProjection, invitation_id).state == "redirected"

      new_invitation =
        Repo.get_by!(InvitationProjection, task_id: task_id, invitee_id: target.id)

      assert new_invitation.state == "pending"
      assert new_invitation.invited_by == user.id
      assert new_invitation.context == "контекст переїжджає"

      refute_borrowed_classes(render(lv))
    end

    test "устаревшее приглашение — человеческая ошибка, не падение", %{conn: conn, user: user} do
      requester = user_fixture()
      task_id = create_task!(requester)
      invitation_id = invite!(requester, task_id, user)

      {:ok, lv, _html} = live(conn, ~p"/")

      # the invitation is answered elsewhere while the board is open;
      # the click event arrives for a card that is already gone
      {:ok, _} = Coordination.decline_invitation(scope_of(user), invitation_id, v(task_id))

      render_click(lv, "accept", %{"invitation" => invitation_id})

      assert render(lv) =~ "На це запрошення вже відповіли."

      refute_borrowed_classes(render(lv))
    end
  end

  describe "язык (018 — выбор в Settings)" do
    test "смена в Settings меняет словарь всюду и переживает перезагрузку", %{
      conn: conn,
      user: user
    } do
      {:ok, _lv, html} = live(conn, ~p"/")
      assert html =~ "Моя дошка"
      # the work screens carry no language switch anymore
      refute html =~ "button.lang"
      refute html =~ "set-language"

      # the choice lives in Settings, languages by their own names
      {:ok, settings_lv, settings_html} = live(conn, ~p"/users/settings")
      assert settings_html =~ "Українська"
      assert settings_html =~ "English"
      assert settings_html =~ "Русский"

      {:ok, _lv, settings_html} =
        settings_lv
        |> form("#language_form", user: %{language: "en"})
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/settings")

      # the settings page itself re-mounted in the new language
      assert settings_html =~ "Your settings"
      assert Accounts.get_user!(user.id).language == "en"

      # a fresh board mount reads the setting from the database
      {:ok, _lv, html} = live(conn, ~p"/")
      assert html =~ "My board"
      assert html =~ "No statuses. Everything you see is derived from what people did."

      refute_borrowed_classes(html)
    end
  end

  describe "живое обновление" do
    test "событие другого пользователя обновляет доску без действий зрителя", %{
      conn: conn,
      user: user
    } do
      worker = user_fixture()
      task_id = create_task!(user, %{title: "Жива заявка"})

      {:ok, lv, html} = live(conn, ~p"/")
      assert html =~ "активних учасників немає"

      # the other person steps in; the board hears the journal signal
      step_in!(worker, task_id)

      html = render(lv)
      assert html =~ "1 працює"
      refute html =~ "активних учасників немає"

      refute_borrowed_classes(render(lv))
    end
  end

  # The instance kind is boot-time application config; the test sets it
  # for its own duration only (the module is async: false).
  defp put_instance_kind(kind) do
    original = Application.get_env(:sponte, :instance_kind)
    Application.put_env(:sponte, :instance_kind, kind)
    on_exit(fn -> Application.put_env(:sponte, :instance_kind, original) end)
  end

  defp subtitle_text(html) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("p.sub")
    |> LazyHTML.text()
    |> String.trim()
  end

  describe "подзаголовок и вид инстанса (026)" do
    test "demo: после даты — подпись словаря на языке человека", %{conn: conn, user: user} do
      put_instance_kind(:demo)

      {:ok, _lv, html} = live(conn, ~p"/")
      assert subtitle_text(html) =~ ~r/^\S.* · демо-дані$/

      {:ok, _user} = Accounts.update_user_language(user, "ru")
      {:ok, _lv, html} = live(conn, ~p"/")
      assert subtitle_text(html) =~ ~r/^\S.* · демо-данные$/

      {:ok, _user} = Accounts.update_user_language(user, "en")
      {:ok, _lv, html} = live(conn, ~p"/")
      assert subtitle_text(html) =~ ~r/^\S.* · demo data$/

      refute_borrowed_classes(html)
    end

    test "не задан: только дата, без разделителя", %{conn: conn} do
      put_instance_kind(nil)

      {:ok, _lv, html} = live(conn, ~p"/")
      sub = subtitle_text(html)
      assert sub != ""
      refute sub =~ "·"
      refute sub =~ "демо"

      refute_borrowed_classes(html)
    end
  end
end
