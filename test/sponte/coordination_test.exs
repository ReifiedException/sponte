# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test; parallel tests of this
# module would block each other.
defmodule Sponte.CoordinationTest do
  use Sponte.DataCase, async: false

  import Sponte.AccountsFixtures

  alias Sponte.Accounts.Scope
  alias Sponte.Coordination
  alias Sponte.Journal
  alias Sponte.Journal.{InvitationProjection, ParticipationProjection, TaskProjection}

  defp scope(user), do: Scope.for_user(user)

  defp create_task!(user, attrs \\ %{}) do
    {:ok, [created, _joined]} =
      Coordination.create_task(scope(user), Map.merge(%{title: "Задача"}, attrs))

    created.task_id
  end

  defp v(task_id), do: Journal.current_version(task_id)

  defp step_in!(user, task_id) do
    {:ok, _} = Coordination.step_in(scope(user), task_id, v(task_id))
  end

  defp invite!(inviter, task_id, invitee, context \\ nil) do
    {:ok, [invited]} =
      Coordination.invite(scope(inviter), task_id, v(task_id), invitee.id, context)

    invited.payload["invitation_id"]
  end

  describe "создание задачи" do
    test "два события: task_created и вход заказчика наблюдателем" do
      user = user_fixture()

      {:ok, [created, joined]} =
        Coordination.create_task(scope(user), %{title: "Выгрузка", description: "к пятнице"})

      assert created.type == "task_created"
      assert created.version == 1
      assert joined.type == "participation_joined"
      assert joined.version == 2
      assert joined.payload["role"] == "observer"

      task = Repo.get!(TaskProjection, created.task_id)
      assert task.open
      assert task.title == "Выгрузка"

      p = Repo.get_by!(ParticipationProjection, task_id: created.task_id, user_id: user.id)
      assert p.role == "observer"
    end
  end

  describe "вход" do
    test "войти может любой аутентифицированный — вход добровольный" do
      owner = user_fixture()
      stranger = user_fixture()
      task_id = create_task!(owner)

      {:ok, [joined]} = Coordination.step_in(scope(stranger), task_id, v(task_id))
      assert joined.payload["role"] == "active"

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: stranger.id)
      assert p.role == "active"
    end

    test "наблюдатель входит — это role_changed, а не второе участие (012)" do
      owner = user_fixture()
      task_id = create_task!(owner)

      # the creator is the task's observer
      {:ok, [changed]} = Coordination.step_in(scope(owner), task_id, v(task_id))
      assert changed.type == "role_changed"
      assert changed.payload == %{"from" => "observer", "to" => "active"}

      assert [p] =
               Repo.all(
                 from(p in ParticipationProjection,
                   where: p.task_id == ^task_id and p.user_id == ^owner.id
                 )
               )

      assert p.role == "active"
      assert p.left_at == nil
    end

    test "активный входит повторно — отказ без события-шума" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      before_version = v(task_id)

      assert {:error, :already_active} =
               Coordination.step_in(scope(worker), task_id, before_version)

      assert v(task_id) == before_version
    end

    test "бывший участник входит снова — участие оживает" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)
      {:ok, _} = Coordination.my_part_done(scope(worker), task_id, v(task_id), leave: true)

      {:ok, [joined]} = Coordination.step_in(scope(worker), task_id, v(task_id))
      assert joined.type == "participation_joined"

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: worker.id)
      assert p.role == "active"
      assert p.left_at == nil
    end
  end

  describe "оценка завершения (017)" do
    defp estimate!(user, task_id, date) do
      {:ok, [event]} = Coordination.estimate(scope(user), task_id, v(task_id), date)
      event
    end

    defp participation_of(user, task_id) do
      Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: user.id)
    end

    test "объявление и пересмотр — одно событие, история в журнале" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      first = Date.add(Date.utc_today(), 5)
      event = estimate!(worker, task_id, first)
      assert event.type == "estimated"
      assert event.payload["date"] == Date.to_iso8601(first)

      p = participation_of(worker, task_id)
      assert p.estimate_date == first
      assert p.estimate_since

      # a revision is the same event with a new date
      revised = Date.add(Date.utc_today(), 12)
      estimate!(worker, task_id, revised)
      assert participation_of(worker, task_id).estimate_date == revised

      dates =
        Journal.task_events(task_id)
        |> Enum.filter(&(&1.type == "estimated"))
        |> Enum.map(& &1.payload["date"])

      assert dates == [Date.to_iso8601(first), Date.to_iso8601(revised)]
    end

    test "снятие — пустая дата; снимать нечего — отказ" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      assert {:error, :no_estimate} =
               Coordination.estimate(scope(worker), task_id, v(task_id), nil)

      estimate!(worker, task_id, Date.add(Date.utc_today(), 3))
      event = estimate!(worker, task_id, nil)
      assert event.payload == %{"date" => nil}

      p = participation_of(worker, task_id)
      assert p.estimate_date == nil
      assert p.estimate_since == nil
    end

    # Task 040 moved the bound: the command layer knows no browser, so a
    # date is "past" only when it is today nowhere on Earth — before
    # yesterday by UTC. The day before yesterday is the first refused.
    test "прошлая дата — мягкий отказ; сегодня — можно" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      assert {:error, :estimate_in_past} =
               Coordination.estimate(
                 scope(worker),
                 task_id,
                 v(task_id),
                 Date.add(Date.utc_today(), -2)
               )

      assert {:ok, _} =
               Coordination.estimate(scope(worker), task_id, v(task_id), Date.utc_today())
    end

    test "наблюдатель и посторонний не оценивают" do
      owner = user_fixture()
      stranger = user_fixture()
      task_id = create_task!(owner)
      tomorrow = Date.add(Date.utc_today(), 1)

      # the creator is an observer — an observer does not estimate
      assert {:error, :not_allowed} =
               Coordination.estimate(scope(owner), task_id, v(task_id), tomorrow)

      assert {:error, :not_allowed} =
               Coordination.estimate(scope(stranger), task_id, v(task_id), tomorrow)
    end

    test "выход гасит оценку без отдельного события — оба варианта" do
      owner = user_fixture()
      stays = user_fixture()
      leaves = user_fixture()
      task_id = create_task!(owner)
      step_in!(stays, task_id)
      step_in!(leaves, task_id)

      estimate!(stays, task_id, Date.add(Date.utc_today(), 5))
      estimate!(leaves, task_id, Date.add(Date.utc_today(), 9))

      {:ok, _} = Coordination.my_part_done(scope(stays), task_id, v(task_id))
      {:ok, _} = Coordination.my_part_done(scope(leaves), task_id, v(task_id), leave: true)

      assert participation_of(stays, task_id).estimate_date == nil
      assert participation_of(leaves, task_id).estimate_date == nil
      # no extra estimated events were written
      assert Enum.count(Journal.task_events(task_id), &(&1.type == "estimated")) == 2
    end
  end

  describe "наблюдение (012, развилка А)" do
    test "посторонний наблюдает — observer-участие" do
      owner = user_fixture()
      watcher = user_fixture()
      task_id = create_task!(owner)

      {:ok, [joined]} = Coordination.observe(scope(watcher), task_id, v(task_id))
      assert joined.type == "participation_joined"
      assert joined.payload["role"] == "observer"

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: watcher.id)
      assert p.role == "observer"
    end

    test "текущий участник — отказ; бывший может вернуться наблюдателем" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      assert {:error, :already_participating} =
               Coordination.observe(scope(owner), task_id, v(task_id))

      assert {:error, :already_participating} =
               Coordination.observe(scope(worker), task_id, v(task_id))

      {:ok, _} = Coordination.my_part_done(scope(worker), task_id, v(task_id), leave: true)
      {:ok, _} = Coordination.observe(scope(worker), task_id, v(task_id))

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: worker.id)
      assert p.role == "observer"
      assert p.left_at == nil
    end
  end

  describe "приглашения" do
    test "пригласить может участник (и наблюдатель), посторонний — нет" do
      owner = user_fixture()
      stranger = user_fixture()
      invitee = user_fixture()
      task_id = create_task!(owner)

      assert {:error, :not_allowed} =
               Coordination.invite(scope(stranger), task_id, v(task_id), invitee.id)

      # the requester is an observer — observers may invite too
      invitation_id = invite!(owner, task_id, invitee, "нужна выгрузка")

      inv = Repo.get!(InvitationProjection, invitation_id)
      assert inv.state == "pending"
      assert inv.invited_by == owner.id
      assert inv.invitee_id == invitee.id
    end

    test "принятие: invite_accepted + активный вход атомарно" do
      owner = user_fixture()
      invitee = user_fixture()
      task_id = create_task!(owner)
      invitation_id = invite!(owner, task_id, invitee)

      {:ok, [accepted, joined]} =
        Coordination.accept_invitation(scope(invitee), invitation_id, v(task_id))

      assert accepted.type == "invite_accepted"
      assert joined.type == "participation_joined"
      assert joined.payload["role"] == "active"
      assert joined.version == accepted.version + 1

      assert Repo.get!(InvitationProjection, invitation_id).state == "accepted"

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: invitee.id)
      assert p.role == "active"
    end

    test "чужое приглашение принять нельзя" do
      owner = user_fixture()
      invitee = user_fixture()
      other = user_fixture()
      task_id = create_task!(owner)
      invitation_id = invite!(owner, task_id, invitee)

      assert {:error, :not_allowed} =
               Coordination.accept_invitation(scope(other), invitation_id, v(task_id))

      assert {:error, :invitation_not_found} =
               Coordination.accept_invitation(scope(invitee), Journal.new_id(), v(task_id))
    end

    test "отклонить может только invitee, только из pending" do
      owner = user_fixture()
      invitee = user_fixture()
      other = user_fixture()
      task_id = create_task!(owner)
      invitation_id = invite!(owner, task_id, invitee)

      assert {:error, :not_allowed} =
               Coordination.decline_invitation(scope(other), invitation_id, v(task_id))

      {:ok, [declined]} =
        Coordination.decline_invitation(scope(invitee), invitation_id, v(task_id))

      assert declined.type == "invite_declined"
      assert Repo.get!(InvitationProjection, invitation_id).state == "declined"

      # no longer pending — accepting after declining is refused
      assert {:error, :not_allowed} =
               Coordination.accept_invitation(scope(invitee), invitation_id, v(task_id))
    end

    test "переадресация: старое redirected, новое pending от переадресовавшего, контекст переносится" do
      owner = user_fixture()
      invitee = user_fixture()
      target = user_fixture()
      task_id = create_task!(owner)
      invitation_id = invite!(owner, task_id, invitee, "нужна выгрузка")

      {:ok, [redirected, new_invited]} =
        Coordination.redirect_invitation(scope(invitee), invitation_id, v(task_id), target.id)

      assert redirected.type == "invite_redirected"
      new_invitation_id = new_invited.payload["invitation_id"]
      assert new_invitation_id != invitation_id

      old = Repo.get!(InvitationProjection, invitation_id)
      assert old.state == "redirected"
      assert old.redirected_to == target.id

      new = Repo.get!(InvitationProjection, new_invitation_id)
      assert new.state == "pending"
      assert new.invitee_id == target.id
      assert new.invited_by == invitee.id
      assert new.context == "нужна выгрузка"
    end

    test "конфликт версии на втором событии не оставляет accepted без входа" do
      owner = user_fixture()
      invitee = user_fixture()
      task_id = create_task!(owner)
      invitation_id = invite!(owner, task_id, invitee)
      stale = v(task_id)

      # Occupy the version after next, leaving a gap: invite_accepted
      # lands in the gap, participation_joined collides — both must
      # roll back together.
      {:ok, _} =
        Journal.append(
          %{actor_id: owner.id, actor_kind: "user"},
          task_id,
          stale + 1,
          "commented",
          %{
            text: "занимаю версию"
          }
        )

      assert {:error, :version_conflict} =
               Coordination.accept_invitation(scope(invitee), invitation_id, stale)

      assert Repo.get!(InvitationProjection, invitation_id).state == "pending"
      assert Repo.get_by(ParticipationProjection, task_id: task_id, user_id: invitee.id) == nil
      refute Enum.any?(Journal.task_events(task_id), &(&1.type == "invite_accepted"))
    end
  end

  describe "моя часть закончена" do
    test "по умолчанию — остаться наблюдателем" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      {:ok, [event]} = Coordination.my_part_done(scope(worker), task_id, v(task_id))
      assert event.type == "role_changed"
      assert event.payload["to"] == "observer"

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: worker.id)
      assert p.role == "observer"
      assert is_nil(p.left_at)
    end

    test "с опцией leave — полный выход" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      {:ok, [event]} = Coordination.my_part_done(scope(worker), task_id, v(task_id), leave: true)
      assert event.type == "participation_left"

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: worker.id)
      assert p.left_at == event.occurred_at
    end

    test "наблюдателю нечего заканчивать — отказ" do
      owner = user_fixture()
      task_id = create_task!(owner)

      assert {:error, :not_allowed} = Coordination.my_part_done(scope(owner), task_id, v(task_id))
    end
  end

  describe "ожидания и рабочие отметки — только активный" do
    test "активный объявляет и разрешает ожидание" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      {:ok, [w]} =
        Coordination.declare_waiting(scope(worker), task_id, v(task_id), %{
          on: "external",
          description: "жду ответа бухгалтерии"
        })

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: worker.id)
      assert p.waiting_since == w.occurred_at

      {:ok, _} = Coordination.resolve_waiting(scope(worker), task_id, v(task_id))

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: worker.id)
      assert is_nil(p.waiting_on)
    end

    test "наблюдатель не ждёт — отказ на waiting, waiting_resolved, noted_time, scope_extended" do
      owner = user_fixture()
      task_id = create_task!(owner)
      observer_scope = scope(owner)

      assert {:error, :not_allowed} =
               Coordination.declare_waiting(observer_scope, task_id, v(task_id), %{
                 description: "жду"
               })

      assert {:error, :not_allowed} =
               Coordination.resolve_waiting(observer_scope, task_id, v(task_id))

      assert {:error, :not_allowed} =
               Coordination.note_time(observer_scope, task_id, v(task_id), %{minutes: 30})

      assert {:error, :not_allowed} =
               Coordination.extend_scope(observer_scope, task_id, v(task_id), %{
                 description: "ещё и отчёт"
               })
    end

    test "активный отмечает время и расширение объёма" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      assert {:ok, [_]} =
               Coordination.note_time(scope(worker), task_id, v(task_id), %{minutes: 90})

      assert {:ok, [_]} =
               Coordination.extend_scope(scope(worker), task_id, v(task_id), %{
                 description: "добавился второй отчёт"
               })
    end
  end

  describe "комментарии" do
    test "комментируют участник и наблюдатель, посторонний — нет" do
      owner = user_fixture()
      worker = user_fixture()
      stranger = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      assert {:ok, [_]} = Coordination.comment(scope(worker), task_id, v(task_id), "делаю")
      assert {:ok, [_]} = Coordination.comment(scope(owner), task_id, v(task_id), "спасибо")

      assert {:error, :not_allowed} =
               Coordination.comment(scope(stranger), task_id, v(task_id), "а я мимо шёл")
    end

    test "полностью вышедший участник не комментирует" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)
      {:ok, _} = Coordination.my_part_done(scope(worker), task_id, v(task_id), leave: true)

      assert {:error, :not_allowed} =
               Coordination.comment(scope(worker), task_id, v(task_id), "вдогонку")
    end
  end

  describe "завершение, переоткрытие, архив" do
    test "завершает только активный; наблюдатель — отказ" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      assert {:error, :not_allowed} =
               Coordination.complete_task(scope(owner), task_id, v(task_id))

      {:ok, [completed]} = Coordination.complete_task(scope(worker), task_id, v(task_id))
      assert completed.type == "completed"
      refute Repo.get!(TaskProjection, task_id).open
    end

    test "переоткрывают бывший участник и наблюдатель, посторонний — нет; активным автор не становится" do
      owner = user_fixture()
      worker = user_fixture()
      stranger = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)
      {:ok, _} = Coordination.my_part_done(scope(worker), task_id, v(task_id), leave: true)

      other = user_fixture()
      step_in!(other, task_id)
      {:ok, _} = Coordination.complete_task(scope(other), task_id, v(task_id))

      assert {:error, :not_allowed} =
               Coordination.reopen_task(scope(stranger), task_id, v(task_id), "не готово")

      # a former participant may reopen — and does not become active again
      {:ok, [_]} =
        Coordination.reopen_task(scope(worker), task_id, v(task_id), "результат неполный")

      assert Repo.get!(TaskProjection, task_id).open

      p = Repo.get_by!(ParticipationProjection, task_id: task_id, user_id: worker.id)
      refute is_nil(p.left_at)

      # ...and so may the observer
      {:ok, _} = Coordination.complete_task(scope(other), task_id, v(task_id))
      {:ok, [_]} = Coordination.reopen_task(scope(owner), task_id, v(task_id), "нужно ещё")
      assert Repo.get!(TaskProjection, task_id).open
    end

    test "причина переоткрытия обязательна — ошибка журнала проходит наверх" do
      owner = user_fixture()
      task_id = create_task!(owner)

      assert {:error, %Ecto.Changeset{}} =
               Coordination.reopen_task(scope(owner), task_id, v(task_id), nil)
    end

    test "архив: только участник и только для завершённой" do
      owner = user_fixture()
      worker = user_fixture()
      stranger = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      assert {:error, :task_not_completed} =
               Coordination.archive_task(scope(owner), task_id, v(task_id))

      {:ok, _} = Coordination.complete_task(scope(worker), task_id, v(task_id))

      assert {:error, :not_allowed} =
               Coordination.archive_task(scope(stranger), task_id, v(task_id))

      {:ok, [archived]} = Coordination.archive_task(scope(owner), task_id, v(task_id))
      assert Repo.get!(TaskProjection, task_id).archived_at == archived.occurred_at
    end
  end

  describe "связи" do
    test "связывает участник любой из двух задач, посторонний — нет" do
      u1 = user_fixture()
      u2 = user_fixture()
      stranger = user_fixture()
      task_a = create_task!(u1, %{title: "А"})
      task_b = create_task!(u2, %{title: "Б"})

      assert {:error, :not_allowed} =
               Coordination.link_tasks(
                 scope(stranger),
                 task_a,
                 v(task_a),
                 task_b,
                 "soft",
                 "needs_other"
               )

      # u2 participates only in Б — but may link А to Б
      {:ok, [_]} =
        Coordination.link_tasks(scope(u2), task_a, v(task_a), task_b, "soft", "needs_other")

      assert {:error, :not_allowed} =
               Coordination.unlink_tasks(scope(stranger), task_a, v(task_a), task_b)

      {:ok, [_]} = Coordination.unlink_tasks(scope(u1), task_a, v(task_a), task_b)
    end
  end

  describe "правка и скрытие содержимого" do
    test "правит и скрывает только автор исходного события" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      {:ok, [comment]} = Coordination.comment(scope(worker), task_id, v(task_id), "черновик")

      assert {:error, :not_allowed} =
               Coordination.revise_content(
                 scope(owner),
                 task_id,
                 v(task_id),
                 comment.event_id,
                 "чистовик"
               )

      {:ok, [revised]} =
        Coordination.revise_content(
          scope(worker),
          task_id,
          v(task_id),
          comment.event_id,
          "чистовик"
        )

      assert revised.payload["target_event_id"] == comment.event_id

      assert {:error, :not_allowed} =
               Coordination.redact_content(
                 scope(owner),
                 task_id,
                 v(task_id),
                 comment.event_id,
                 "секрет"
               )

      {:ok, [redacted]} =
        Coordination.redact_content(
          scope(worker),
          task_id,
          v(task_id),
          comment.event_id,
          "секрет"
        )

      assert redacted.payload["reason"] == "секрет"
    end

    test "событие вне задачи — event_not_found" do
      owner = user_fixture()
      task_id = create_task!(owner)
      other_task = create_task!(owner, %{title: "Другая"})
      [other_event | _] = Journal.task_events(other_task)

      assert {:error, :event_not_found} =
               Coordination.revise_content(
                 scope(owner),
                 task_id,
                 v(task_id),
                 other_event.event_id,
                 "текст"
               )
    end
  end

  describe "название и описание" do
    test "меняют активные и автор задачи; прочий наблюдатель — отказ" do
      owner = user_fixture()
      worker = user_fixture()
      bystander = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      # a non-creator observer
      step_in!(bystander, task_id)
      {:ok, _} = Coordination.my_part_done(scope(bystander), task_id, v(task_id))

      {:ok, [_]} =
        Coordination.change_title(scope(worker), task_id, v(task_id), "Точнее")

      # the requester-observer refines the wording — allowed
      {:ok, [_]} =
        Coordination.change_title(scope(owner), task_id, v(task_id), "Ещё точнее")

      assert {:error, :not_allowed} =
               Coordination.change_title(scope(bystander), task_id, v(task_id), "А я бы так")

      {:ok, [_]} =
        Coordination.change_description(scope(owner), task_id, v(task_id), "к четвергу")

      assert Repo.get!(TaskProjection, task_id).title == "Ещё точнее"
      assert Repo.get!(TaskProjection, task_id).description == "к четвергу"
    end
  end

  describe "версии" do
    test "конфликт версии отдаётся наверх как есть" do
      owner = user_fixture()
      task_id = create_task!(owner)
      stale = v(task_id)

      {:ok, _} = Coordination.comment(scope(owner), task_id, stale, "раз")

      assert {:error, :version_conflict} =
               Coordination.comment(scope(owner), task_id, stale, "два")
    end
  end
end
