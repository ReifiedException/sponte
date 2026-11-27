# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test.
defmodule Sponte.CircleEntryTest do
  use Sponte.DataCase, async: false

  import Swoosh.TestAssertions
  import Sponte.AccountsFixtures

  alias Sponte.{Accounts, Board, Circles, Coordination, Journal, Notifications}
  alias Sponte.Accounts.Scope
  alias SponteWeb.Vocabulary

  defp scope_of(user), do: Scope.for_user(user)

  defp v(task_id), do: Journal.current_version(task_id)

  defp cv(circle_id), do: Circles.Journal.current_version(circle_id)

  defp create_task!(user, attrs \\ %{}) do
    {:ok, [created, _]} =
      Coordination.create_task(scope_of(user), Map.merge(%{title: "Задача"}, attrs))

    created.task_id
  end

  defp step_in!(user, task_id) do
    {:ok, _} = Coordination.step_in(scope_of(user), task_id, v(task_id))
    :ok
  end

  defp circle_with_member!(holder, member, name \\ "Коло") do
    {:ok, event} = Circles.create_circle(scope_of(holder), %{name: name})
    circle_id = event.circle_id
    {:ok, invited} = Circles.invite(scope_of(holder), circle_id, cv(circle_id), member.id)
    invitation_id = invited.payload["invitation_id"]
    {:ok, _} = Circles.accept_invitation(scope_of(member), invitation_id, cv(circle_id))
    circle_id
  end

  defp member_task!(member) do
    task_id = create_task!(member)
    step_in!(member, task_id)
    task_id
  end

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

  defp to_address(email) do
    [{_name, address}] = email.to
    address
  end

  describe "право — чисто механическое" do
    test "без круга — отказ" do
      outsider = user_fixture()
      worker = user_fixture()
      task_id = member_task!(worker)

      assert {:error, :not_allowed} =
               Coordination.enter_by_circle(scope_of(outsider), task_id, v(task_id), "причина")
    end

    test "член — наблюдатель, не активный: права нет" do
      holder = user_fixture()
      member = user_fixture()
      requester = user_fixture()
      circle_with_member!(holder, member)

      # the member only watches the task
      task_id = create_task!(requester)
      {:ok, _} = Coordination.observe(scope_of(member), task_id, v(task_id))

      assert {:error, :not_allowed} =
               Coordination.enter_by_circle(scope_of(holder), task_id, v(task_id), "причина")
    end

    test "завершённая задача — отказ" do
      holder = user_fixture()
      member = user_fixture()
      circle_with_member!(holder, member)
      task_id = member_task!(member)
      {:ok, _} = Coordination.complete_task(scope_of(member), task_id, v(task_id))

      assert {:error, :not_allowed} =
               Coordination.enter_by_circle(scope_of(holder), task_id, v(task_id), "причина")
    end

    test "уже причастный (даже отклонивший приглашение) — отказ" do
      holder = user_fixture()
      member = user_fixture()
      circle_with_member!(holder, member)
      task_id = member_task!(member)

      # a declined invitation is an involvement fact — the holder
      # already sees the task, the entry right does not apply
      {:ok, [invited]} = Coordination.invite(scope_of(member), task_id, v(task_id), holder.id)

      {:ok, _} =
        Coordination.decline_invitation(
          scope_of(holder),
          invited.payload["invitation_id"],
          v(task_id)
        )

      assert {:error, :not_allowed} =
               Coordination.enter_by_circle(scope_of(holder), task_id, v(task_id), "причина")
    end

    test "выход члена из круга гасит право, но не видимость прошлых входов" do
      holder = user_fixture()
      member = user_fixture()
      circle_id = circle_with_member!(holder, member)

      entered_id = member_task!(member)

      {:ok, _} =
        Coordination.enter_by_circle(scope_of(holder), entered_id, v(entered_id), "звірка")

      later_id = member_task!(member)
      {:ok, _} = Circles.leave(scope_of(member), circle_id, cv(circle_id))

      # no right for new entries…
      assert {:error, :not_allowed} =
               Coordination.enter_by_circle(scope_of(holder), later_id, v(later_id), "звірка")

      # …but the earlier involvement is ordinary and monotonic
      assert Board.task_view(scope_of(holder), entered_id) != nil
    end

    test "причина обязательна: пустая и пробельная — отказ, события нет" do
      holder = user_fixture()
      member = user_fixture()
      circle_with_member!(holder, member)
      task_id = member_task!(member)

      before = length(Journal.task_events(task_id))

      assert {:error, :reason_required} =
               Coordination.enter_by_circle(scope_of(holder), task_id, v(task_id), "")

      assert {:error, :reason_required} =
               Coordination.enter_by_circle(scope_of(holder), task_id, v(task_id), "   ")

      assert length(Journal.task_events(task_id)) == before
    end
  end

  describe "акт" do
    test "событие с причиной и circle_ids; наблюдение создано; повторный вход невозможен" do
      holder = user_fixture()
      member = user_fixture()
      circle_id = circle_with_member!(holder, member)
      task_id = member_task!(member)

      circle_events_before = Repo.aggregate(Sponte.Circles.Event, :count)

      {:ok, [event]} =
        Coordination.enter_by_circle(scope_of(holder), task_id, v(task_id), "потрібна звірка")

      assert event.type == "circle_entry"
      assert event.payload["role"] == "observer"
      assert event.payload["reason"] == "потрібна звірка"
      assert event.payload["circle_ids"] == [circle_id]

      # ordinary observer participation — the task view opens
      tv = Board.task_view(scope_of(holder), task_id)
      assert Enum.any?(tv.participants, &(&1.user_id == holder.id and &1.role == "observer"))

      # entering again: the holder is involved now — refused
      assert {:error, :not_allowed} =
               Coordination.enter_by_circle(scope_of(holder), task_id, v(task_id), "ще раз")

      # isolation: nothing appeared in the circles journal
      assert Repo.aggregate(Sponte.Circles.Event, :count) == circle_events_before
    end

    test "несколько кругов дают право одинаково — основание фиксирует все" do
      holder = user_fixture()
      member = user_fixture()
      first = circle_with_member!(holder, member, "Перше")
      second = circle_with_member!(holder, member, "Друге")
      task_id = member_task!(member)

      {:ok, [event]} =
        Coordination.enter_by_circle(scope_of(holder), task_id, v(task_id), "звірка")

      assert Enum.sort(event.payload["circle_ids"]) == Enum.sort([first, second])
    end

    test "устаревшая версия — version_conflict" do
      holder = user_fixture()
      member = user_fixture()
      circle_with_member!(holder, member)
      task_id = member_task!(member)

      stale = v(task_id)
      {:ok, _} = Coordination.comment(scope_of(member), task_id, stale, "рухаємось")

      assert {:error, :version_conflict} =
               Coordination.enter_by_circle(scope_of(holder), task_id, stale, "звірка")
    end
  end

  describe "подача основания (семантика №6)" do
    test "видящий круг видит имя; не видящий — факт без имени" do
      holder = user_fixture()
      member = user_fixture()
      circle_with_member!(holder, member, "Закупівлі")
      task_id = member_task!(member)

      {:ok, [event]} =
        Coordination.enter_by_circle(scope_of(holder), task_id, v(task_id), "потрібна звірка")

      base_ctx = %{
        names: %{},
        titles: %{},
        attachments: %{},
        revised: %{},
        redacted: %{},
        viewer_id: member.id,
        now: DateTime.utc_now()
      }

      # the member sees the circle — the name is in the line
      seeing_ctx =
        Map.put(
          base_ctx,
          :circles,
          Circles.circle_names(scope_of(member), [event.payload |> Map.get("circle_ids") |> hd()])
        )

      # The line is built in the default English locale: English quotes
      # around the name (task 043).
      line = Vocabulary.history_line(event, seeing_ctx)
      assert line =~ "“Закупівлі”"
      assert line =~ "потрібна звірка"

      # a viewer with no sight of the circle — the bare fact
      blind_line = Vocabulary.history_line(event, Map.put(base_ctx, :circles, %{}))
      refute blind_line =~ "Закупівлі"
      assert blind_line =~ "потрібна звірка"
    end
  end

  describe "уведомления" do
    test "immediate нет; наблюдатель задачи получает вход в дайджесте — без имени невидимого круга" do
      holder = user_fixture()
      member = user_fixture()
      watcher = user_fixture()
      {:ok, watcher} = Accounts.update_user_language(watcher, "ru")

      circle_with_member!(holder, member, "Таємне коло")

      # the watcher requested the task, the member works in it
      task_id = create_task!(watcher, %{title: "Звіт"})
      step_in!(member, task_id)

      {:ok, _} = Coordination.enter_by_circle(scope_of(holder), task_id, v(task_id), "звірка")

      drain_mailbox()
      Notifications.deliver_immediate()
      # no immediate mail about the entry
      refute_email_sent()

      Notifications.deliver_digest()

      holder_name = Vocabulary.display_name(holder)

      # the entering holder is a watcher now and gets a digest of their
      # own — pick the requester-watcher's letter by address
      emails = collect_emails()
      assert %{} = email = Enum.find(emails, &(to_address(&1) == watcher.email))
      assert email.text_body =~ "#{holder_name} открывает себе задачу по праву круга: звірка"
      # the watcher does not see the circle — no name leaks
      refute email.text_body =~ "Таємне коло"
    end
  end
end
