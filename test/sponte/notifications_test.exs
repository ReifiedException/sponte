# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test.
defmodule Sponte.NotificationsTest do
  use Sponte.DataCase, async: false

  import Swoosh.TestAssertions
  import Sponte.AccountsFixtures

  alias Sponte.{Accounts, Circles, Coordination, Journal, Notifications}
  alias Sponte.Accounts.Scope
  alias Sponte.Notifications.Delivery
  alias SponteWeb.Vocabulary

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

  defp to_address(email) do
    [{_name, address}] = email.to
    address
  end

  # The auth fixtures deliver login emails of their own; drain the
  # mailbox so assertions see only what the consumer sends.
  defp drain_mailbox do
    receive do
      {:email, _} -> drain_mailbox()
    after
      0 -> :ok
    end
  end

  defp collect_emails(acc \\ []) do
    receive do
      {:email, email} -> collect_emails([email | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  describe "немедленные: приглашение" do
    test "письмо приглашённому на его языке; автору — ничего" do
      inviter = user_fixture()
      invitee = user_fixture()
      {:ok, invitee} = Accounts.update_user_language(invitee, "ru")

      task_id = create_task!(inviter, %{title: "Запуск асистента"})

      {:ok, _} =
        Coordination.invite(
          scope_of(inviter),
          task_id,
          v(task_id),
          invitee.id,
          "Потрібен твій погляд"
        )

      drain_mailbox()
      assert Notifications.deliver_immediate() > 0

      inviter_name = Vocabulary.display_name(inviter)

      assert_email_sent(fn email ->
        assert to_address(email) == invitee.email
        assert email.subject == "Sponte: #{inviter_name} приглашает вас в задачу"
        assert email.text_body =~ "«Запуск асистента»"
        assert email.text_body =~ "«Потрібен твій погляд»"
        assert email.text_body =~ "Ответить можно на доске: #{SponteWeb.Endpoint.url()}/"
      end)

      # nothing else went out — in particular nothing to the author
      refute_email_sent()
    end
  end

  describe "немедленные: ожидание на человека" do
    test "письмо тому, кого ждут; в письме — кто, чего, в какой задаче" do
      waiter = user_fixture()
      awaited = user_fixture()

      task_id = create_task!(waiter, %{title: "Звіт для фінансистів"})
      step_in!(waiter, task_id)
      step_in!(awaited, task_id)

      {:ok, _} =
        Coordination.declare_waiting(scope_of(waiter), task_id, v(task_id), %{
          on: "person",
          ref: awaited.id,
          description: "перевірити підписи"
        })

      drain_mailbox()
      Notifications.deliver_immediate()

      waiter_name = Vocabulary.display_name(waiter)

      assert_email_sent(fn email ->
        assert to_address(email) == awaited.email
        assert email.subject == "Sponte: #{waiter_name} чекає на вас"
        assert email.text_body =~ "«Звіт для фінансистів»"
        assert email.text_body =~ "оголошує очікування: перевірити підписи"
        assert email.text_body =~ "/tasks/#{task_id}"
      end)

      refute_email_sent()
    end

    test "ожидание на непричастного: письмо называет задачу — упоминание и есть видимость" do
      waiter = user_fixture()
      named = user_fixture()

      task_id = create_task!(waiter, %{title: "Прайс для дилерів"})
      step_in!(waiter, task_id)

      # the named person was never in the task: the wait itself is the
      # involvement fact, so the title is legitimately theirs to see
      {:ok, _} =
        Coordination.declare_waiting(scope_of(waiter), task_id, v(task_id), %{
          on: "person",
          ref: named.id,
          description: "фінальні націнки"
        })

      drain_mailbox()
      Notifications.deliver_immediate()

      assert_email_sent(fn email ->
        assert to_address(email) == named.email
        assert email.text_body =~ "«Прайс для дилерів»"
      end)
    end

    test "свободное ожидание без человека не шлёт ничего" do
      waiter = user_fixture()
      task_id = create_task!(waiter)
      step_in!(waiter, task_id)

      {:ok, _} =
        Coordination.declare_waiting(scope_of(waiter), task_id, v(task_id), %{
          description: "жду ответа вендора"
        })

      drain_mailbox()
      Notifications.deliver_immediate()
      refute_email_sent()
    end
  end

  describe "немедленные: переоткрытие" do
    test "письма всем когда-либо активным; наблюдателю и автору — нет" do
      requester = user_fixture()
      worker = user_fixture()
      former = user_fixture()

      task_id = create_task!(requester, %{title: "Дашборд закупівель"})
      step_in!(worker, task_id)
      step_in!(former, task_id)
      # former is now an observer — but was active once
      {:ok, _} = Coordination.my_part_done(scope_of(former), task_id, v(task_id))
      {:ok, _} = Coordination.complete_task(scope_of(worker), task_id, v(task_id))

      # the requester (observer, never active) reopens
      {:ok, _} =
        Coordination.reopen_task(scope_of(requester), task_id, v(task_id), "потрібен ще розріз")

      drain_mailbox()
      Notifications.deliver_immediate()

      assert_email_sent(fn email ->
        assert to_address(email) == worker.email
        assert email.subject == "Sponte: задачу перевідкрито — Дашборд закупівель"
        assert email.text_body =~ "перевідкриває задачу: потрібен ще розріз"
      end)

      assert_email_sent(fn email ->
        assert to_address(email) == former.email
      end)

      # the reopening requester got nothing
      refute_email_sent()
    end
  end

  describe "идемпотентность и курсор" do
    test "повторный прогон по тем же событиям не шлёт ничего" do
      inviter = user_fixture()
      invitee = user_fixture()

      task_id = create_task!(inviter)
      {:ok, _} = Coordination.invite(scope_of(inviter), task_id, v(task_id), invitee.id)

      drain_mailbox()
      assert Notifications.deliver_immediate() > 0
      assert_email_sent()

      # the cursor lives in a table — a fresh run starts from it
      assert Notifications.deliver_immediate() == 0
      refute_email_sent()
    end

    test "ретрай пачки после сбоя на середине не шлёт отправленные письма второй раз" do
      inviter = user_fixture()
      first = user_fixture()
      second = user_fixture()

      task_id = create_task!(inviter)
      {:ok, _} = Coordination.invite(scope_of(inviter), task_id, v(task_id), first.id)
      {:ok, _} = Coordination.invite(scope_of(inviter), task_id, v(task_id), second.id)

      # The crash happened between the two emails: the first is in the
      # delivery log, the cursor never advanced — exactly the state an
      # Oban retry starts from.
      [e1, _e2] =
        Journal.events_after(0, 100) |> Enum.filter(&(&1.type == "invited"))

      Delivery.record("immediate", "#{e1.event_id}:#{e1.payload["invitee_id"]}")

      drain_mailbox()
      assert Notifications.deliver_immediate() > 0

      assert_email_sent(fn email -> assert to_address(email) == second.email end)
      refute_email_sent()
    end
  end

  describe "дневное резюме" do
    test "группировка по задачам, язык получателя, свои события не входят" do
      observer = user_fixture()
      {:ok, observer} = Accounts.update_user_language(observer, "ru")
      worker = user_fixture()

      # the observer requested both tasks and watches them
      t1 = create_task!(observer, %{title: "Опитування користувачів"})
      t2 = create_task!(observer, %{title: "Запуск асистента"})
      step_in!(worker, t1)
      step_in!(worker, t2)
      {:ok, _} = Coordination.comment(scope_of(worker), t1, v(t1), "чернетка готова")

      # all actives of t2 wait → the task stands, and the digest says so
      {:ok, _} =
        Coordination.declare_waiting(scope_of(worker), t2, v(t2), %{
          on: "external",
          description: "відповіді вендора"
        })

      # the observer's own comment is not news to them
      {:ok, _} = Coordination.comment(scope_of(observer), t1, v(t1), "власний коментар")

      drain_mailbox()
      Notifications.deliver_digest()

      worker_name = Vocabulary.display_name(worker)

      assert_email_sent(fn email ->
        assert to_address(email) == observer.email
        assert email.subject == "Sponte: что происходило за день"
        assert email.text_body =~ "Что сдвинулось:"
        assert email.text_body =~ "«Опитування користувачів»"
        assert email.text_body =~ "«Запуск асистента» — стоит — причины видны"
        assert email.text_body =~ "#{worker_name} комментирует: «чернетка готова»"
        assert email.text_body =~ "#{worker_name} входит в задачу"
        refute email.text_body =~ "власний коментар"
        assert email.text_body =~ "/tasks/#{t1}"
      end)

      # the worker watches nothing — one letter total
      refute_email_sent()
    end

    test "нечего сказать — письма нет вовсе" do
      observer = user_fixture()
      worker = user_fixture()

      task_id = create_task!(observer)
      step_in!(worker, task_id)

      # two days later nothing happened: no events in the window, the
      # task is still moving (idle 2 days) — no email
      drain_mailbox()
      Notifications.deliver_digest(DateTime.add(DateTime.utc_now(), 2, :day))
      refute_email_sent()
    end

    test "пересечение порога остывания попадает в резюме ровно один раз" do
      observer = user_fixture()
      worker = user_fixture()

      # the digest runs "two days from now" (so today's events fall out
      # of its one-day window); the last activity is backdated so the
      # task crosses the cooling threshold exactly on digest day
      digest_day = DateTime.add(DateTime.utc_now(), 2, :day)
      last_activity = DateTime.add(digest_day, -5, :day)

      task_id = create_task!(observer, %{title: "Тиха задача"})
      step_in!(worker, task_id)

      # the newest event carries a backdated occurred_at — activity
      # freezes five days before digest day
      {:ok, _} =
        Coordination.extend_scope(scope_of(worker), task_id, v(task_id), %{
          description: "останній рух",
          occurred_at: last_activity
        })

      drain_mailbox()
      Notifications.deliver_digest(digest_day)

      assert_email_sent(fn email ->
        assert to_address(email) == observer.email
        assert email.text_body =~ "Без руху:"
        assert email.text_body =~ "«Тиха задача» — остигає"
      end)

      refute_email_sent()

      # the next day the task is still cooling — but that is old news
      Notifications.deliver_digest(DateTime.add(digest_day, 1, :day))
      refute_email_sent()
    end

    test "добровольный наблюдатель (012) получает резюме о чужой задаче" do
      watcher = user_fixture()
      author = user_fixture()
      worker = user_fixture()

      task_id = create_task!(author, %{title: "Знайдена в загальній картині"})
      step_in!(worker, task_id)
      {:ok, _} = Coordination.observe(scope_of(watcher), task_id, v(task_id))
      {:ok, _} = Coordination.comment(scope_of(worker), task_id, v(task_id), "є прогрес")

      drain_mailbox()
      Notifications.deliver_digest()

      # the task's author gets a digest too — pick the watcher's out
      assert %{} = email = Enum.find(collect_emails(), &(to_address(&1) == watcher.email))
      assert email.text_body =~ "«Знайдена в загальній картині»"
      assert email.text_body =~ "є прогрес"
    end

    test "резюме не называет заголовок невидимой получателю задачи" do
      observer = user_fixture()
      worker = user_fixture()

      watched = create_task!(observer, %{title: "Відкрита задача"})
      hidden = create_task!(worker, %{title: "Секретна вилка"})
      step_in!(worker, watched)

      {:ok, _} =
        Coordination.link_tasks(
          scope_of(worker),
          watched,
          v(watched),
          hidden,
          "soft",
          "needs_other"
        )

      drain_mailbox()
      Notifications.deliver_digest()

      assert %{} = email = Enum.find(collect_emails(), &(to_address(&1) == observer.email))
      assert email.text_body =~ "«Відкрита задача»"
      # the linked event reaches the digest as a fact without a title
      refute email.text_body =~ "Секретна вилка"
    end

    test "ретрай в тот же день не шлёт резюме второй раз" do
      observer = user_fixture()
      worker = user_fixture()

      task_id = create_task!(observer, %{title: "Опитування"})
      step_in!(worker, task_id)
      {:ok, _} = Coordination.comment(scope_of(worker), task_id, v(task_id), "рухаємось")

      now = DateTime.utc_now()

      drain_mailbox()
      Notifications.deliver_digest(now)
      assert_email_sent(fn email -> assert to_address(email) == observer.email end)

      # an Oban retry after a mid-loop failure reruns the whole loop —
      # the per-day delivery log keeps the digest single
      Notifications.deliver_digest(now)
      refute_email_sent()
    end
  end

  # -- Circles (task 022) ----------------------------------------------------

  defp create_circle!(holder, attrs \\ %{}) do
    {:ok, event} = Circles.create_circle(scope_of(holder), Map.merge(%{name: "Коло"}, attrs))
    event.circle_id
  end

  defp circle_invite!(holder, circle_id, invitee) do
    version = Circles.Journal.current_version(circle_id)
    {:ok, event} = Circles.invite(scope_of(holder), circle_id, version, invitee.id)
    event.payload["invitation_id"]
  end

  defp circle_accept!(invitee, circle_id, invitation_id) do
    version = Circles.Journal.current_version(circle_id)
    {:ok, _} = Circles.accept_invitation(scope_of(invitee), invitation_id, version)
    :ok
  end

  describe "круги: немедленное приглашение" do
    test "письмо приглашённому на его языке; повторный прогон молчит" do
      holder = user_fixture()
      invitee = user_fixture()
      {:ok, invitee} = Accounts.update_user_language(invitee, "ru")

      circle_id = create_circle!(holder, %{name: "Закупівлі", description: "Ad hoc гурт"})
      circle_invite!(holder, circle_id, invitee)

      drain_mailbox()
      assert Notifications.deliver_immediate() > 0

      holder_name = Vocabulary.display_name(holder)

      assert_email_sent(fn email ->
        assert to_address(email) == invitee.email
        assert email.subject == "Sponte: #{holder_name} зовёт вас в круг"
        assert email.text_body =~ "«Закупівлі»"
        assert email.text_body =~ "«Ad hoc гурт»"

        assert email.text_body =~
                 "Ответить можно на странице кругов: #{SponteWeb.Endpoint.url()}/circles"
      end)

      # nothing else went out — in particular nothing to the holder
      refute_email_sent()

      assert Notifications.deliver_immediate() == 0
      refute_email_sent()
    end

    test "приглашение, отвеченное до прогона, письма не порождает" do
      holder = user_fixture()
      invitee = user_fixture()

      circle_id = create_circle!(holder)
      invitation_id = circle_invite!(holder, circle_id, invitee)
      circle_accept!(invitee, circle_id, invitation_id)

      drain_mailbox()
      assert Notifications.deliver_immediate() == 0
      refute_email_sent()
    end

    test "принятие, отклонение и выход не порождают немедленных писем" do
      holder = user_fixture()
      first = user_fixture()
      second = user_fixture()

      circle_id = create_circle!(holder)
      first_inv = circle_invite!(holder, circle_id, first)
      second_inv = circle_invite!(holder, circle_id, second)

      # both invitations told once
      drain_mailbox()
      assert Notifications.deliver_immediate() == 2
      drain_mailbox()

      circle_accept!(first, circle_id, first_inv)

      {:ok, _} =
        Circles.decline_invitation(
          scope_of(second),
          second_inv,
          Circles.Journal.current_version(circle_id)
        )

      {:ok, _} =
        Circles.leave(scope_of(first), circle_id, Circles.Journal.current_version(circle_id))

      # circle events also never enter the task-journal routing: the
      # task cursor has nothing to process
      assert Notifications.deliver_immediate() == 0
      refute_email_sent()
    end
  end

  describe "круги: резюме держателю" do
    test "принятие, отклонение и выход — в дайджесте держателя, на его языке" do
      holder = user_fixture()
      {:ok, holder} = Accounts.update_user_language(holder, "ru")
      joined = user_fixture()
      declined = user_fixture()

      circle_id = create_circle!(holder, %{name: "Закупівлі"})
      joined_inv = circle_invite!(holder, circle_id, joined)
      declined_inv = circle_invite!(holder, circle_id, declined)

      circle_accept!(joined, circle_id, joined_inv)

      {:ok, _} =
        Circles.decline_invitation(
          scope_of(declined),
          declined_inv,
          Circles.Journal.current_version(circle_id)
        )

      {:ok, _} =
        Circles.leave(scope_of(joined), circle_id, Circles.Journal.current_version(circle_id))

      drain_mailbox()
      Notifications.deliver_digest()

      joined_name = Vocabulary.display_name(joined)
      declined_name = Vocabulary.display_name(declined)

      assert_email_sent(fn email ->
        assert to_address(email) == holder.email
        # the one neutral subject fits a circle-only digest too
        assert email.subject == "Sponte: что происходило за день"
        assert email.text_body =~ "В ваших кругах:"
        assert email.text_body =~ "«Закупівлі»"
        assert email.text_body =~ "#{joined_name} входит в круг"
        assert email.text_body =~ "#{joined_name} выходит из круга"
        assert email.text_body =~ "#{declined_name} отклоняет приглашение"
        assert email.text_body =~ "/circles"
      end)

      # the members watch no tasks and hold no circles — one letter total
      refute_email_sent()
    end

    test "кругу без ответов сказать нечего — письма держателю нет" do
      holder = user_fixture()
      invitee = user_fixture()

      circle_id = create_circle!(holder)
      # a pending invitation is not an answer yet
      circle_invite!(holder, circle_id, invitee)

      drain_mailbox()
      Notifications.deliver_digest()
      refute_email_sent()
    end
  end
end
