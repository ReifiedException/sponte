# async: false — the task-journal advisory lock inside a sandbox
# transaction is held until the end of the test.
defmodule Sponte.LensTest do
  use Sponte.DataCase, async: false

  import Sponte.AccountsFixtures

  alias Sponte.Accounts.Scope
  alias Sponte.{Board, Circles, Coordination, Journal}
  alias Sponte.Board.Visibility
  alias Sponte.Circles.Lens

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

  defp circle_with_member!(holder, member) do
    {:ok, event} = Circles.create_circle(scope_of(holder), %{name: "Коло"})
    circle_id = event.circle_id
    {:ok, invited} = Circles.invite(scope_of(holder), circle_id, cv(circle_id), member.id)
    invitation_id = invited.payload["invitation_id"]
    {:ok, _} = Circles.accept_invitation(scope_of(member), invitation_id, cv(circle_id))
    {circle_id, invitation_id}
  end

  defp lens_entries(holder, circle_id, member) do
    %{members: members} = Lens.for_holder(scope_of(holder), circle_id)
    %{entries: entries} = Enum.find(members, &(&1.user_id == member.id))
    entries
  end

  describe "две подачи строки" do
    test "причастная задача — обычная строка; непричастная — анонимная, без id" do
      holder = user_fixture()
      member = user_fixture()
      {circle_id, _} = circle_with_member!(holder, member)

      # the holder requested this task — an involvement fact exists
      shared_id = create_task!(holder, %{title: "Спільна задача"})
      step_in!(member, shared_id)

      # the member's own task — the holder has no connecting fact
      private_id = create_task!(member, %{title: "Прихована задача"})
      step_in!(member, private_id)

      entries = lens_entries(holder, circle_id, member)
      assert length(entries) == 2

      visible = Enum.find(entries, &(&1.kind == :task))
      assert visible.task.task_id == shared_id
      assert visible.task.title == "Спільна задача"
      assert visible.picture.state == :moving

      anonymous = Enum.find(entries, &(&1.kind == :anonymous))
      assert anonymous.state == :moving
      assert %DateTime{} = anonymous.last_activity_at
      # the structure itself carries no task id and nothing textual
      assert Map.keys(anonymous) |> Enum.sort() == [:kind, :last_activity_at, :state]
    end

    test "«стоит» в анонимной строке — факт без текста ожиданий" do
      holder = user_fixture()
      member = user_fixture()
      {circle_id, _} = circle_with_member!(holder, member)

      task_id = create_task!(member, %{title: "Закрита"})
      step_in!(member, task_id)

      {:ok, _} =
        Coordination.declare_waiting(scope_of(member), task_id, v(task_id), %{
          description: "секретна причина"
        })

      [entry] = lens_entries(holder, circle_id, member)
      assert entry.kind == :anonymous
      assert entry.state == :waiting
      refute inspect(entry) =~ "секретна причина"
    end
  end

  describe "источник строк" do
    test "наблюдение и завершённые задачи не показываются" do
      holder = user_fixture()
      member = user_fixture()
      {circle_id, _} = circle_with_member!(holder, member)

      # the member only watches this one (they created it — observer join)
      create_task!(member, %{title: "Лише спостерігає"})

      # active but completed
      done_id = create_task!(member)
      step_in!(member, done_id)
      {:ok, _} = Coordination.complete_task(scope_of(member), done_id, v(done_id))

      assert lens_entries(holder, circle_id, member) == []
    end

    test "член без активных задач — пустой список, но в линзе присутствует" do
      holder = user_fixture()
      member = user_fixture()
      {circle_id, _} = circle_with_member!(holder, member)

      %{members: [%{user_id: member_id, entries: []}]} =
        Lens.for_holder(scope_of(holder), circle_id)

      assert member_id == member.id
    end

    test "немонотонность: вышедший исчезает; pending и declined в линзе отсутствуют" do
      holder = user_fixture()
      leaver = user_fixture()
      pending = user_fixture()
      declined = user_fixture()
      {circle_id, _} = circle_with_member!(holder, leaver)

      task_id = create_task!(leaver)
      step_in!(leaver, task_id)

      {:ok, invited} = Circles.invite(scope_of(holder), circle_id, cv(circle_id), pending.id)
      _pending_inv = invited.payload["invitation_id"]

      {:ok, invited} = Circles.invite(scope_of(holder), circle_id, cv(circle_id), declined.id)

      {:ok, _} =
        Circles.decline_invitation(
          scope_of(declined),
          invited.payload["invitation_id"],
          cv(circle_id)
        )

      assert %{members: [%{user_id: leaver_id}]} = Lens.for_holder(scope_of(holder), circle_id)
      assert leaver_id == leaver.id

      {:ok, _} = Circles.leave(scope_of(leaver), circle_id, cv(circle_id))
      assert %{members: []} = Lens.for_holder(scope_of(holder), circle_id)
    end
  end

  describe "только держатель" do
    test "члену и постороннему линза не отдаётся" do
      holder = user_fixture()
      member = user_fixture()
      outsider = user_fixture()
      {circle_id, _} = circle_with_member!(holder, member)

      assert Lens.for_holder(scope_of(member), circle_id) == nil
      assert Lens.for_holder(scope_of(outsider), circle_id) == nil
      assert Lens.for_holder(scope_of(holder), Ecto.UUID.generate()) == nil
    end
  end

  describe "чистое чтение" do
    test "обращение к линзе не порождает событий ни в одном журнале" do
      holder = user_fixture()
      member = user_fixture()
      {circle_id, _} = circle_with_member!(holder, member)

      task_id = create_task!(member)
      step_in!(member, task_id)

      events_before = Repo.aggregate(Sponte.Journal.Event, :count)
      circle_events_before = Repo.aggregate(Sponte.Circles.Event, :count)

      %{members: [_]} = Lens.for_holder(scope_of(holder), circle_id)

      assert Repo.aggregate(Sponte.Journal.Event, :count) == events_before
      assert Repo.aggregate(Sponte.Circles.Event, :count) == circle_events_before
    end

    test "линза не расширяет видимость: анонимная задача для держателя не существует" do
      holder = user_fixture()
      member = user_fixture()
      {circle_id, _} = circle_with_member!(holder, member)

      private_id = create_task!(member, %{title: "Прихована"})
      step_in!(member, private_id)

      [%{kind: :anonymous}] = lens_entries(holder, circle_id, member)

      refute Visibility.visible?(scope_of(holder), private_id)
      assert Board.task_view(scope_of(holder), private_id) == nil
      assert Board.task_history(scope_of(holder), private_id) == []
    end
  end
end
