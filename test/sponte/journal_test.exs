# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test; parallel tests of this
# module would block each other.
defmodule Sponte.JournalTest do
  use Sponte.DataCase, async: false

  import Sponte.AccountsFixtures

  alias Sponte.Journal
  alias Sponte.Journal.{InvitationProjection, ParticipationProjection, TaskProjection}

  defp actor(user), do: %{actor_id: user.id, actor_kind: "user"}

  defp create_task(actor, attrs \\ %{}) do
    task_id = Journal.new_id()
    payload = Map.merge(%{title: "Отчёт для финансов"}, attrs)
    {:ok, event} = Journal.append(actor, task_id, 0, "task_created", payload)
    {task_id, event}
  end

  defp join(actor, task_id, role \\ "active") do
    v = Journal.current_version(task_id)
    {:ok, _} = Journal.append(actor, task_id, v, "participation_joined", %{role: role})
  end

  describe "append/5 и проекция задачи" do
    test "task_created пишет событие v1 и открытую проекцию" do
      user = user_fixture()
      {task_id, event} = create_task(actor(user))

      assert event.version == 1
      assert event.payload["title"] == "Отчёт для финансов"

      task = Repo.get!(TaskProjection, task_id)
      assert task.open
      assert task.title == "Отчёт для финансов"
      assert task.last_activity_at == event.occurred_at
    end

    test "конкурентная запись с одной expected_version — version_conflict" do
      user = user_fixture()
      {task_id, _} = create_task(actor(user))

      assert {:ok, _} = Journal.append(actor(user), task_id, 1, "commented", %{text: "а"})

      assert {:error, :version_conflict} =
               Journal.append(actor(user), task_id, 1, "commented", %{text: "б"})
    end

    test "событие по несуществующей задаче — task_not_found" do
      user = user_fixture()

      assert {:error, :task_not_found} =
               Journal.append(actor(user), Journal.new_id(), 1, "commented", %{text: "эй"})
    end

    test "каждое событие двигает last_activity_at" do
      user = user_fixture()
      {task_id, created} = create_task(actor(user))

      {:ok, comment} = Journal.append(actor(user), task_id, 1, "commented", %{text: "ок"})

      task = Repo.get!(TaskProjection, task_id)
      assert task.last_activity_at == comment.occurred_at
      assert DateTime.compare(comment.occurred_at, created.occurred_at) in [:gt, :eq]
    end
  end

  describe "append_many/4" do
    test "составная операция: последовательные версии, один сигнал" do
      user = user_fixture()
      task_id = Journal.new_id()
      Phoenix.PubSub.subscribe(Sponte.PubSub, Journal.pubsub_topic())

      {:ok, [created, joined]} =
        Journal.append_many(actor(user), task_id, 0, [
          {"task_created", %{title: "Пакетом"}},
          {"participation_joined", %{role: "observer"}}
        ])

      assert created.version == 1
      assert joined.version == 2
      assert Repo.get!(TaskProjection, task_id).open

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: user.id)
      assert p.role == "observer"

      assert_receive {:journal, :appended}
      refute_receive {:journal, :appended}
    end

    test "конфликт версии на втором событии откатывает оба" do
      user = user_fixture()
      {task_id, _} = create_task(actor(user))

      # Occupy version 3 leaving a gap at 2: the batch below writes
      # v2 fine and collides on v3 — atomicity must roll back both.
      {:ok, _} = Journal.append(actor(user), task_id, 2, "commented", %{text: "занимаю v3"})

      assert {:error, :version_conflict} =
               Journal.append_many(actor(user), task_id, 1, [
                 {"commented", %{text: "первое"}},
                 {"commented", %{text: "второе"}}
               ])

      versions = Journal.task_events(task_id) |> Enum.map(& &1.version)
      assert versions == [1, 3]
    end

    test "невалидное событие в пачке откатывает всю пачку" do
      user = user_fixture()
      {task_id, _} = create_task(actor(user))

      assert {:error, %Ecto.Changeset{}} =
               Journal.append_many(actor(user), task_id, 1, [
                 {"commented", %{text: "норм"}},
                 {"reopened", %{}}
               ])

      assert Journal.current_version(task_id) == 1
    end
  end

  describe "участие и ожидания" do
    test "вход, ожидание, разрешение, выход" do
      user = user_fixture()
      {task_id, _} = create_task(actor(user))
      join(actor(user), task_id)

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: user.id)
      assert p.role == "active"
      assert is_nil(p.left_at)

      {:ok, w} =
        Journal.append(actor(user), task_id, 2, "waiting", %{
          on: "external",
          description: "жду ответа бухгалтерии"
        })

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: user.id)
      assert p.waiting_on["description"] == "жду ответа бухгалтерии"
      assert p.waiting_since == w.occurred_at

      {:ok, _} = Journal.append(actor(user), task_id, 3, "waiting_resolved", %{})
      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: user.id)
      assert is_nil(p.waiting_on)
      assert is_nil(p.waiting_since)

      {:ok, left} =
        Journal.append(actor(user), task_id, 4, "participation_left", %{role: "active"})

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: user.id)
      assert p.left_at == left.occurred_at
    end

    test "ожидание не-участника — not_a_participant" do
      user = user_fixture()
      stranger = user_fixture()
      {task_id, _} = create_task(actor(user))

      assert {:error, :not_a_participant} =
               Journal.append(actor(stranger), task_id, 1, "waiting", %{
                 on: "external",
                 description: "жду"
               })
    end

    test "смена роли на observer снимает ожидание" do
      user = user_fixture()
      {task_id, _} = create_task(actor(user))
      join(actor(user), task_id)

      {:ok, _} =
        Journal.append(actor(user), task_id, 2, "waiting", %{on: "external", description: "жду"})

      {:ok, _} =
        Journal.append(actor(user), task_id, 3, "role_changed", %{
          from: "active",
          to: "observer"
        })

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: user.id)
      assert p.role == "observer"
      assert is_nil(p.waiting_on)
    end
  end

  describe "семантические инварианты" do
    test "переоткрытие без причины отклоняется" do
      user = user_fixture()
      {task_id, _} = create_task(actor(user))
      {:ok, _} = Journal.append(actor(user), task_id, 1, "completed", %{})

      assert {:error, %Ecto.Changeset{}} =
               Journal.append(actor(user), task_id, 2, "reopened", %{})

      assert {:ok, _} =
               Journal.append(actor(user), task_id, 2, "reopened", %{reason: "результат неполный"})

      assert Repo.get!(TaskProjection, task_id).open
    end

    test "hard-связь запрещает завершение зависимой задачи — и только его" do
      user = user_fixture()
      {dependent, _} = create_task(actor(user), %{title: "Зависимая"})
      {required, _} = create_task(actor(user), %{title: "Требуемая"})

      {:ok, _} =
        Journal.append(actor(user), dependent, 1, "linked", %{
          other_task_id: required,
          kind: "hard",
          direction: "needs_other"
        })

      assert {:error, :blocked_by_hard_link} =
               Journal.append(actor(user), dependent, 2, "completed", %{})

      # everything else is allowed
      assert {:ok, _} = Journal.append(actor(user), dependent, 2, "commented", %{text: "ждём"})

      {:ok, _} = Journal.append(actor(user), required, 1, "completed", %{})
      assert {:ok, _} = Journal.append(actor(user), dependent, 3, "completed", %{})
    end

    test "цикл hard-связей запрещён" do
      user = user_fixture()
      {a, _} = create_task(actor(user), %{title: "А"})
      {b, _} = create_task(actor(user), %{title: "Б"})

      {:ok, _} =
        Journal.append(actor(user), a, 1, "linked", %{
          other_task_id: b,
          kind: "hard",
          direction: "needs_other"
        })

      assert {:error, :hard_link_cycle} =
               Journal.append(actor(user), b, 1, "linked", %{
                 other_task_id: a,
                 kind: "hard",
                 direction: "needs_other"
               })
    end
  end

  describe "приглашения" do
    test "судьба приглашения: pending → redirected с адресатом" do
      inviter = user_fixture()
      invitee = user_fixture()
      target = user_fixture()
      {task_id, _} = create_task(actor(inviter))

      invitation_id = Journal.new_id()

      {:ok, _} =
        Journal.append(actor(inviter), task_id, 1, "invited", %{
          invitation_id: invitation_id,
          invitee_id: invitee.id,
          context: "нужна выгрузка"
        })

      inv = Repo.get!(InvitationProjection, invitation_id)
      assert inv.state == "pending"
      assert inv.invited_by == inviter.id

      {:ok, _} =
        Journal.append(actor(invitee), task_id, 2, "invite_redirected", %{
          invitation_id: invitation_id,
          to_user_id: target.id
        })

      inv = Repo.get!(InvitationProjection, invitation_id)
      assert inv.state == "redirected"
      assert inv.redirected_to == target.id
    end
  end

  describe "журнал как публичный контракт" do
    test "events_after отдаёт события строго по возрастанию курсора" do
      user = user_fixture()
      {task_id, first} = create_task(actor(user))
      {:ok, _} = Journal.append(actor(user), task_id, 1, "commented", %{text: "раз"})
      {:ok, _} = Journal.append(actor(user), task_id, 2, "commented", %{text: "два"})

      cursor = first.event_id - 1
      ids = Journal.events_after(cursor) |> Enum.map(& &1.event_id)
      assert ids == Enum.sort(ids)
      assert length(ids) >= 3

      # catching up from the middle loses no tail
      [head | _] = ids
      rest = Journal.events_after(head) |> Enum.map(& &1.event_id)
      assert rest == tl(ids)
    end

    test "журнал append-only: UPDATE отклоняется базой" do
      user = user_fixture()
      {_task_id, _} = create_task(actor(user))

      assert_raise Postgrex.Error, ~r/append-only/, fn ->
        Repo.update_all(from(e in Sponte.Journal.Event), set: [type: "commented"])
      end
    end
  end
end
