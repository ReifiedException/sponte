# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test.
defmodule Sponte.BoardVisibilityTest do
  use Sponte.DataCase, async: false

  import Sponte.AccountsFixtures

  alias Sponte.Accounts.Scope
  alias Sponte.{Board, Coordination, Journal}
  alias Sponte.Board.Visibility

  defp scope(user), do: Scope.for_user(user)

  defp v(task_id), do: Journal.current_version(task_id)

  defp create_task!(user, attrs \\ %{}) do
    {:ok, [created, _]} =
      Coordination.create_task(scope(user), Map.merge(%{title: "Задача"}, attrs))

    created.task_id
  end

  defp step_in!(user, task_id) do
    {:ok, _} = Coordination.step_in(scope(user), task_id, v(task_id))
    :ok
  end

  defp invite!(inviter, task_id, invitee) do
    {:ok, [invited]} = Coordination.invite(scope(inviter), task_id, v(task_id), invitee.id)
    invited.payload["invitation_id"]
  end

  describe "каждый вид причастности открывает задачу" do
    test "активный, наблюдатель, бывший — видят; посторонний — нет" do
      author = user_fixture()
      active = user_fixture()
      watcher = user_fixture()
      former = user_fixture()
      outsider = user_fixture()

      task_id = create_task!(author)
      step_in!(active, task_id)
      step_in!(former, task_id)
      {:ok, _} = Coordination.observe(scope(watcher), task_id, v(task_id))
      {:ok, _} = Coordination.my_part_done(scope(former), task_id, v(task_id), leave: true)

      for user <- [author, active, watcher, former] do
        assert Visibility.visible?(scope(user), task_id)
        assert %{task: %{task_id: ^task_id}} = Board.task_view(scope(user), task_id)
      end

      refute Visibility.visible?(scope(outsider), task_id)
      assert Board.task_view(scope(outsider), task_id) == nil
    end

    test "приглашение в любой судьбе: pending, declined, redirected — и переадресат" do
      author = user_fixture()
      pending = user_fixture()
      declined = user_fixture()
      redirecting = user_fixture()
      target = user_fixture()

      task_id = create_task!(author)

      invite!(author, task_id, pending)

      declined_inv = invite!(author, task_id, declined)
      {:ok, _} = Coordination.decline_invitation(scope(declined), declined_inv, v(task_id))

      redirected_inv = invite!(author, task_id, redirecting)

      {:ok, _} =
        Coordination.redirect_invitation(
          scope(redirecting),
          redirected_inv,
          v(task_id),
          target.id
        )

      # they were called, they knew of the task — every fate keeps it
      # visible, including the one who declined and the one who passed
      # the invitation on
      for user <- [pending, declined, redirecting, target] do
        assert Visibility.visible?(scope(user), task_id)
        assert %{task: %{task_id: ^task_id}} = Board.task_view(scope(user), task_id)
      end
    end

    test "названный в ожидании видит; видимость переживает разрешение ожидания" do
      author = user_fixture()
      worker = user_fixture()
      named = user_fixture()

      task_id = create_task!(author)
      step_in!(worker, task_id)

      refute Visibility.visible?(scope(named), task_id)

      # the UI only offers people already in the task, but the command
      # layer accepts any ref — visibility must follow the event
      {:ok, _} =
        Coordination.declare_waiting(scope(worker), task_id, v(task_id), %{
          on: "person",
          ref: named.id,
          description: "фінальні націнки"
        })

      assert Visibility.visible?(scope(named), task_id)

      # involvement is irreversible: the projection clears the wait,
      # the journal keeps the fact
      {:ok, _} = Coordination.resolve_waiting(scope(worker), task_id, v(task_id))
      assert Visibility.visible?(scope(named), task_id)

      # a free-text wait mentioning nobody opens nothing
      other_task = create_task!(author)
      step_in!(worker, other_task)

      {:ok, _} =
        Coordination.declare_waiting(scope(worker), other_task, v(other_task), %{
          on: "external",
          description: "жду Марину з бухгалтерії"
        })

      refute Visibility.visible?(scope(named), other_task)
    end
  end

  describe "непричастный не видит ничего" do
    test "все точки чтения дают пустоту, неотличимую от несуществующего" do
      author = user_fixture()
      worker = user_fixture()
      outsider = user_fixture()

      task_id = create_task!(author, %{title: "Закрите погодження"})
      other_id = create_task!(author, %{title: "Друга закрита"})
      step_in!(worker, task_id)

      {:ok, _} =
        Coordination.link_tasks(
          scope(worker),
          task_id,
          v(task_id),
          other_id,
          "soft",
          "needs_other"
        )

      out = scope(outsider)

      assert Board.for_user(out) == %{doing: [], waiting: [], invited: [], observing: []}
      assert Board.overview(out) == []
      assert Board.overview_links(out) == []
      assert Board.task_view(out, task_id) == nil
      assert Board.task_history(out, task_id) == []
      assert Board.task_titles(out, [task_id, other_id]) == %{}
      assert Board.picture(out, task_id) == nil
      assert Board.pictures(out, [task_id, other_id]) == %{}
      assert Journal.events_after(out, 0, 100) == []

      # candidates never name invisible tasks
      own = create_task!(outsider)
      candidate_ids = Board.link_candidates(out, own) |> Enum.map(& &1.task_id)
      refute task_id in candidate_ids
      refute other_id in candidate_ids
    end
  end

  describe "монотонность" do
    test "бывший участник видит задачу и события после своего выхода" do
      author = user_fixture()
      former = user_fixture()
      stayer = user_fixture()

      task_id = create_task!(author)
      step_in!(former, task_id)
      step_in!(stayer, task_id)
      {:ok, _} = Coordination.my_part_done(scope(former), task_id, v(task_id), leave: true)

      {:ok, [after_leave]} =
        Coordination.comment(scope(stayer), task_id, v(task_id), "після виходу")

      assert Visibility.visible?(scope(former), task_id)

      history = Board.task_history(scope(former), task_id)
      assert Enum.any?(history, &(&1.event_id == after_leave.event_id))
      # the full past comes with the task — first event included
      assert hd(history).type == "task_created"
    end
  end

  describe "связь через границу — факт без заголовка" do
    setup do
      alice = user_fixture()
      bob = user_fixture()

      mine = create_task!(alice, %{title: "Оффер кандидату"})
      theirs = create_task!(bob, %{title: "Погодження вилки"})
      step_in!(alice, mine)

      {:ok, _} =
        Coordination.link_tasks(scope(alice), mine, v(mine), theirs, "hard", "needs_other")

      %{alice: alice, bob: bob, mine: mine, theirs: theirs}
    end

    test "обе стороны видят факт, ни одна не видит чужой заголовок", ctx do
      # alice sees her side: the link is there, the title is not
      assert [link] = Board.task_view(scope(ctx.alice), ctx.mine).links
      assert link.other_task_id == ctx.theirs
      assert link.other_title == nil
      assert link.kind == "hard"
      assert link.direction == :needs_other

      # bob sees the mirror: same fact, alice's title hidden from him
      assert [link] = Board.task_view(scope(ctx.bob), ctx.theirs).links
      assert link.other_task_id == ctx.mine
      assert link.other_title == nil
      assert link.direction == :needed_by_other
    end

    test "overview_links отдаёт связь при одном видимом конце; при нуле — нет", ctx do
      assert [%{kind: :hard}] = Board.overview_links(scope(ctx.alice))
      assert [%{kind: :hard}] = Board.overview_links(scope(ctx.bob))

      outsider = user_fixture()
      assert Board.overview_links(scope(outsider)) == []
    end

    test "hard-запрет работает через границу и ничего не раскрывает", ctx do
      assert {:error, :blocked_by_hard_link} =
               Coordination.complete_task(scope(ctx.alice), ctx.mine, v(ctx.mine))
    end
  end

  describe "круг видимости в task_view" do
    test "бывшие и приглашения с судьбой; принявший и вернувшийся — среди участников" do
      author = user_fixture()
      former = user_fixture()
      declined = user_fixture()
      accepted = user_fixture()

      task_id = create_task!(author)
      step_in!(former, task_id)
      {:ok, _} = Coordination.my_part_done(scope(former), task_id, v(task_id), leave: true)

      declined_inv = invite!(author, task_id, declined)
      {:ok, _} = Coordination.decline_invitation(scope(declined), declined_inv, v(task_id))

      accepted_inv = invite!(author, task_id, accepted)
      {:ok, _} = Coordination.accept_invitation(scope(accepted), accepted_inv, v(task_id))

      tv = Board.task_view(scope(author), task_id)

      former_id = former.id
      declined_id = declined.id
      assert [%{user_id: ^former_id}] = tv.circle.former
      assert [%{invitee_id: ^declined_id, state: "declined"}] = tv.circle.invited

      # the accepted invitee is a participant, not a circle row
      assert Enum.any?(tv.participants, &(&1.user_id == accepted.id))
      refute Enum.any?(tv.circle.invited, &(&1.invitee_id == accepted.id))
    end
  end

  describe "журнал для viewer-потребителя" do
    test "events_after/3 отдаёт только события видимых задач; системный вариант — всё" do
      author = user_fixture()
      reader = user_fixture()

      visible_task = create_task!(author)
      hidden_task = create_task!(author)
      {:ok, _} = Coordination.observe(scope(reader), visible_task, v(visible_task))

      viewer_events = Journal.events_after(scope(reader), 0, 100)

      assert viewer_events != []
      assert Enum.all?(viewer_events, &(&1.task_id == visible_task))

      system_events = Journal.events_after(0, 100)
      assert Enum.any?(system_events, &(&1.task_id == hidden_task))

      # the cursor is global: ids keep their journal numbering
      assert Enum.map(viewer_events, & &1.event_id) ==
               system_events
               |> Enum.filter(&(&1.task_id == visible_task))
               |> Enum.map(& &1.event_id)
    end
  end
end
