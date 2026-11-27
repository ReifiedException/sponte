# async: false — shared journal discipline with the rest of the suite.
defmodule SponteWeb.CirclesLiveTest do
  use SponteWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Sponte.AccountsFixtures

  alias Sponte.Accounts.Scope
  alias Sponte.Circles
  alias SponteWeb.Vocabulary

  setup :register_and_log_in_user

  defp scope_of(user), do: Scope.for_user(user)

  defp v(circle_id), do: Circles.Journal.current_version(circle_id)

  defp create_circle!(holder, attrs) do
    {:ok, event} = Circles.create_circle(scope_of(holder), Map.merge(%{name: "Коло"}, attrs))
    event.circle_id
  end

  defp invite!(holder, circle_id, invitee) do
    {:ok, event} = Circles.invite(scope_of(holder), circle_id, v(circle_id), invitee.id)
    event.payload["invitation_id"]
  end

  defp accept!(invitee, circle_id, invitation_id) do
    {:ok, _} = Circles.accept_invitation(scope_of(invitee), invitation_id, v(circle_id))
    :ok
  end

  defp step_in!(user, task_id) do
    {:ok, _} =
      Sponte.Coordination.step_in(
        scope_of(user),
        task_id,
        Sponte.Journal.current_version(task_id)
      )

    :ok
  end

  describe "создание круга" do
    test "форма → круг в «Кола, які ви тримаєте»", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/circles")

      lv |> element("button", "Нове коло…") |> render_click()

      html =
        lv
        |> form(".waitform")
        |> render_submit(%{name: "Закупівлі", description: "Все про постачання"})

      assert html =~ "Закупівлі"
      assert has_element?(lv, "#zone-circles-held", "Закупівлі")
      assert has_element?(lv, "#zone-circles-held", "Все про постачання")

      refute_borrowed_classes(render(lv))
    end

    test "пустое имя не создаёт ничего", %{conn: conn, user: user} do
      {:ok, lv, _html} = live(conn, ~p"/circles")

      lv |> element("button", "Нове коло…") |> render_click()
      lv |> form(".waitform") |> render_submit(%{name: "   "})

      assert has_element?(lv, "#zone-circles-held", "Ви не тримаєте жодного кола")
      assert Circles.for_user(scope_of(user)).held == []

      refute_borrowed_classes(render(lv))
    end
  end

  describe "приглашение держателем" do
    test "один клик по имени — приглашение без ответа в составе", %{conn: conn, user: holder} do
      invitee = user_fixture()
      circle_id = create_circle!(holder, %{name: "Закупівлі"})

      {:ok, lv, _html} = live(conn, ~p"/circles")

      lv |> element("button", "Запросити…") |> render_click()

      lv
      |> element(
        ~s(#held-#{circle_id} button[phx-value-to="#{invitee.id}"]),
        Vocabulary.display_name(invitee)
      )
      |> render_click()

      assert has_element?(lv, "#zone-circles-held", Vocabulary.display_name(invitee))
      assert has_element?(lv, "#zone-circles-held", "запрошення без відповіді")

      refute_borrowed_classes(render(lv))
    end
  end

  describe "принятие через диалог согласия" do
    test "диалог проговаривает полный грант; согласие вводит в круг", %{conn: conn, user: invitee} do
      holder = user_fixture()
      circle_id = create_circle!(holder, %{name: "Закупівлі"})
      invite!(holder, circle_id, invitee)

      holder_name = Vocabulary.display_name(holder)

      {:ok, lv, html} = live(conn, ~p"/circles")
      assert html =~ "#{holder_name} кличе вас у коло"

      # the dialog is not on the page until the person moves to accept
      refute has_element?(lv, "#consent-dialog")

      html = lv |> element("button", "Увійти в коло…") |> render_click()

      # the full grant, spelled out with the holder's name — the lens
      # and the reasoned entry, the visibility of every entry, the
      # irreversible tail — plus the honest "not in the product yet"
      assert html =~ "Ви дозволяєте #{holder_name} бачити, чим ви зайняті"
      assert html =~ "входити у ваші задачі, щоразу з обов&#39;язковою причиною"
      assert html =~ "Кожен такий вхід видно вам і всім причетним до задачі"
      assert html =~ "лишаються видимими #{holder_name} назавжди"
      assert html =~ "І те, і інше працює з моменту вашої згоди."

      lv |> element("button", "Погодитися й увійти в коло") |> render_click()

      assert has_element?(lv, "#zone-circles-in", "Закупівлі")
      assert has_element?(lv, "#zone-circles-in", "Тримає #{holder_name}")
      assert [%{circle: circle}] = Circles.for_user(scope_of(invitee)).member_of
      assert circle.circle_id == circle_id

      refute_borrowed_classes(render(lv))
    end

    test "отклонение: круг не появляется среди моих, но остаётся видимым", %{
      conn: conn,
      user: invitee
    } do
      holder = user_fixture()
      circle_id = create_circle!(holder, %{name: "Закупівлі"})
      invite!(holder, circle_id, invitee)

      {:ok, lv, _html} = live(conn, ~p"/circles")

      lv |> element("button", "Відхилити") |> render_click()

      assert has_element?(lv, "#zone-circle-invitations", "У коло вас ніхто не кличе")
      assert has_element?(lv, "#zone-circles-in", "Ви не в жодному колі")

      # they were called, they knew: the circle page still answers
      {:ok, _lv, html} = live(conn, ~p"/circles/#{circle_id}")
      assert html =~ "Закупівлі"

      refute_borrowed_classes(render(lv))
    end
  end

  describe "выход из круга" do
    test "кнопка выхода гасит членство", %{conn: conn, user: member} do
      holder = user_fixture()
      circle_id = create_circle!(holder, %{name: "Закупівлі"})
      invitation_id = invite!(holder, circle_id, member)
      accept!(member, circle_id, invitation_id)

      {:ok, lv, _html} = live(conn, ~p"/circles")
      assert has_element?(lv, "#zone-circles-in", "Закупівлі")

      lv |> element("button", "Вийти з кола") |> render_click()

      assert has_element?(lv, "#zone-circles-in", "Ви не в жодному колі")
      assert Circles.for_user(scope_of(member)).member_of == []

      refute_borrowed_classes(render(lv))
    end
  end

  describe "страница круга и видимость" do
    test "причастный видит держателя и состав с судьбами", %{conn: conn, user: member} do
      holder = user_fixture()
      declined = user_fixture()
      circle_id = create_circle!(holder, %{name: "Закупівлі"})

      invitation_id = invite!(holder, circle_id, member)
      accept!(member, circle_id, invitation_id)

      declined_inv = invite!(holder, circle_id, declined)
      {:ok, _} = Circles.decline_invitation(scope_of(declined), declined_inv, v(circle_id))

      {:ok, _lv, html} = live(conn, ~p"/circles/#{circle_id}")

      assert html =~ "Закупівлі"
      assert html =~ "Тримає #{Vocabulary.display_name(holder)}"
      assert html =~ "тримає коло"
      assert html =~ "у колі"
      assert html =~ Vocabulary.display_name(declined)
      assert html =~ "запрошення відхилено"

      refute_borrowed_classes(html)
    end

    test "индикатор на доске: имя при одном приглашении, счётчик при нескольких", %{
      conn: conn,
      user: invitee
    } do
      first_holder = user_fixture()
      circle_id = create_circle!(first_holder, %{name: "Закупівлі"})
      invitation_id = invite!(first_holder, circle_id, invitee)

      {:ok, lv, _html} = live(conn, ~p"/")

      # one invitation — the caller is named; no accept buttons on the board
      assert has_element?(
               lv,
               "#circle-call",
               "#{Vocabulary.display_name(first_holder)} кличе вас у коло"
             )

      refute has_element?(lv, "#circle-call button")
      refute has_element?(lv, "button", "Погодитися й увійти в коло")

      # the indicator is a link to the circles page
      {:ok, _circles_lv, html} =
        lv |> element("#circle-call") |> render_click() |> follow_redirect(conn, ~p"/circles")

      assert html =~ "Кличуть у коло"

      # a second invitation turns the name into a counter — live
      {:ok, lv, _html} = live(conn, ~p"/")
      second_holder = user_fixture()
      second_circle = create_circle!(second_holder, %{name: "Друге коло"})
      invite!(second_holder, second_circle, invitee)

      assert has_element?(lv, "#circle-call", "Вас кличуть у 2 кола")

      # answering both clears the indicator
      accept!(invitee, circle_id, invitation_id)

      [second_inv] =
        Circles.pending_invitations(scope_of(invitee)) |> Enum.map(& &1.invitation_id)

      {:ok, _} =
        Circles.decline_invitation(scope_of(invitee), second_inv, v(second_circle))

      refute has_element?(lv, "#circle-call")

      refute_borrowed_classes(render(lv))
    end

    test "линза держателя: обе подачи строк, без id и текстов в анонимной", %{
      conn: conn,
      user: holder
    } do
      member = user_fixture()
      idle = user_fixture()
      circle_id = create_circle!(holder, %{name: "Закупівлі"})

      accept!(member, circle_id, invite!(holder, circle_id, member))
      accept!(idle, circle_id, invite!(holder, circle_id, idle))

      # the holder requested this task — the ordinary row
      {:ok, [created, _]} =
        Sponte.Coordination.create_task(scope_of(holder), %{title: "Спільний звіт"})

      shared_id = created.task_id

      {:ok, _} =
        Sponte.Coordination.step_in(
          scope_of(member),
          shared_id,
          Sponte.Journal.current_version(shared_id)
        )

      # the member's own task with a declared wait — the anonymous row
      {:ok, [created, _]} =
        Sponte.Coordination.create_task(scope_of(member), %{title: "Прихований аудит"})

      private_id = created.task_id

      {:ok, _} =
        Sponte.Coordination.step_in(
          scope_of(member),
          private_id,
          Sponte.Journal.current_version(private_id)
        )

      {:ok, _} =
        Sponte.Coordination.declare_waiting(
          scope_of(member),
          private_id,
          Sponte.Journal.current_version(private_id),
          %{description: "секретна причина"}
        )

      {:ok, lv, html} = live(conn, ~p"/circles/#{circle_id}")

      assert html =~ "Чим зайняте коло"
      assert has_element?(lv, "#lens", "у 2 задачах")

      # the ordinary row: title and link
      assert html =~ "Спільний звіт"
      assert has_element?(lv, ~s(#lens a[href="/tasks/#{shared_id}"]))

      # the anonymous row: the fact and the temperature, standing as a
      # bare fact — no title, no wait text, no task id in the DOM
      assert html =~ "задача, до якої ви не причетні"
      assert html =~ "стоїть"
      refute html =~ "Прихований аудит"
      refute html =~ "секретна причина"
      refute html =~ private_id

      # the member with no active tasks — a neutral line, present too
      assert has_element?(lv, "#lens", "зараз не працює в жодній задачі")

      refute_borrowed_classes(render(lv))
    end

    test "линза только у держателя; члену секция не показывается", %{conn: conn, user: member} do
      holder = user_fixture()
      circle_id = create_circle!(holder, %{name: "Закупівлі"})
      accept!(member, circle_id, invite!(holder, circle_id, member))

      {:ok, lv, html} = live(conn, ~p"/circles/#{circle_id}")

      # the member sees the roster, not the lens
      assert html =~ "Хто в колі"
      refute has_element?(lv, "#lens")
      refute html =~ "Чим зайняте коло"

      refute_borrowed_classes(render(lv))
    end

    test "вход с причиной: кнопка на анонимной строке, единообразный диалог, акт и обе подачи",
         %{conn: conn, user: holder} do
      member = user_fixture()
      requester = user_fixture()
      circle_id = create_circle!(holder, %{name: "Закупівлі"})
      accept!(member, circle_id, invite!(holder, circle_id, member))

      # an ordinary row: the holder requested this task
      {:ok, [shared, _]} =
        Sponte.Coordination.create_task(scope_of(holder), %{title: "Спільний звіт"})

      step_in!(member, shared.task_id)

      # two anonymous rows: the requester's task and the member's own
      {:ok, [first, _]} =
        Sponte.Coordination.create_task(scope_of(requester), %{title: "Перший аудит"})

      step_in!(member, first.task_id)

      {:ok, [second, _]} =
        Sponte.Coordination.create_task(scope_of(member), %{title: "Другий аудит"})

      step_in!(member, second.task_id)

      {:ok, lv, html} = live(conn, ~p"/circles/#{circle_id}")

      # the button lives on anonymous rows only — the ordinary row is
      # already a link to the task
      assert [_, _] = Regex.scan(~r/phx-value-ref="([^"]+)"/, html)
      refute html =~ ~r/<a[^>]*href="\/tasks\/[^"]*"[^>]*>[^<]*Відкрити собі/

      [ref_one, ref_two] =
        Regex.scan(~r/phx-value-ref="([^"]+)"/, html) |> Enum.map(fn [_, ref] -> ref end)

      # the dialog is identical for any task: no titles, no names, only
      # the opaque ref differs
      dialog_one =
        lv
        |> element(~s(button[phx-value-ref="#{ref_one}"]))
        |> render_click()
        |> then(fn _ -> lv |> element("#entry-dialog") |> render() end)

      lv |> element("#entry-dialog button", "Скасувати") |> render_click()

      dialog_two =
        lv
        |> element(~s(button[phx-value-ref="#{ref_two}"]))
        |> render_click()
        |> then(fn _ -> lv |> element("#entry-dialog") |> render() end)

      strip = &String.replace(&1, ~r/(phx-value-ref|value)="[^"]*"/, ~s(\\1="REF"))
      assert strip.(dialog_one) == strip.(dialog_two)

      for dialog <- [dialog_one, dialog_two] do
        assert dialog =~ "Ви відкриваєте собі задачу, до якої не причетні"
        assert dialog =~ "Заголовок і зміст стануть видимі вам — назавжди"
        refute dialog =~ "Перший аудит"
        refute dialog =~ "Другий аудит"
        refute dialog =~ Vocabulary.display_name(member)
      end

      # the act: confirm with a reason — straight to the task page
      result =
        lv |> form("#entry-dialog form") |> render_submit(%{reason: "потрібна звірка"})

      {:ok, _task_lv, task_html} = follow_redirect(result, conn)

      # the holder sees their own row with the circle name as a link,
      # punctuation tight against the name
      assert task_html =~ "відкриваєте собі задачу за правом кола"
      assert task_html =~ ~s(href="/circles/#{circle_id}")
      assert task_html =~ "«Закупівлі»</a>: потрібна звірка"
    end

    test "не видящий круг причастный видит факт без имени круга", %{conn: conn, user: requester} do
      holder = user_fixture()
      member = user_fixture()
      circle_id = create_circle!(holder, %{name: "Таємне коло"})
      accept!(member, circle_id, invite!(holder, circle_id, member))

      {:ok, [created, _]} =
        Sponte.Coordination.create_task(scope_of(requester), %{title: "Звіт"})

      task_id = created.task_id
      step_in!(member, task_id)

      {:ok, _} =
        Sponte.Coordination.enter_by_circle(
          scope_of(holder),
          task_id,
          Sponte.Journal.current_version(task_id),
          "звірка"
        )

      {:ok, _lv, html} = live(conn, ~p"/tasks/#{task_id}")

      # the bare fact with the reason — the circle's name is nowhere in
      # the HTML of a viewer who does not see the circle
      assert html =~ "відкриває собі задачу за правом кола: звірка"
      refute html =~ "Таємне коло"
      refute html =~ ~s(href="/circles/#{circle_id}")

      refute_borrowed_classes(html)
    end

    test "непричастному круг неотличим от несуществующего", %{conn: conn} do
      holder = user_fixture()
      circle_id = create_circle!(holder, %{name: "Таємне коло"})

      # the circle page answers exactly like a missing id
      assert {:error, {:live_redirect, %{to: "/circles"}}} = live(conn, ~p"/circles/#{circle_id}")

      assert {:error, {:live_redirect, %{to: "/circles"}}} =
               live(conn, ~p"/circles/#{Ecto.UUID.generate()}")

      # and the lists know nothing of it
      {:ok, _lv, html} = live(conn, ~p"/circles")
      refute html =~ "Таємне коло"

      refute_borrowed_classes(html)
    end
  end
end
