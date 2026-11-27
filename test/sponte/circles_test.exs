# async: false — the task-journal isolation tests append to the task
# journal, whose advisory lock inside a sandbox transaction is held
# until the end of the test.
defmodule Sponte.CirclesTest do
  use Sponte.DataCase, async: false

  import Sponte.AccountsFixtures

  alias Sponte.Accounts.Scope
  alias Sponte.Board.Visibility
  alias Sponte.{Circles, Coordination, Journal}
  alias Sponte.Circles.MembershipProjection

  defp scope_of(user), do: Scope.for_user(user)

  defp v(circle_id), do: Circles.Journal.current_version(circle_id)

  defp create_circle!(holder, attrs \\ %{}) do
    {:ok, event} =
      Circles.create_circle(scope_of(holder), Map.merge(%{name: "Бухгалтерія"}, attrs))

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

  defp membership(invitation_id), do: Repo.get!(MembershipProjection, invitation_id)

  describe "создание круга" do
    test "создатель становится держателем; имя обязательно" do
      holder = user_fixture()
      circle_id = create_circle!(holder, %{name: "Закупівлі", description: "Ad hoc"})

      %{circle: circle, memberships: []} = Circles.circle_view(scope_of(holder), circle_id)
      assert circle.holder_id == holder.id
      assert circle.name == "Закупівлі"
      assert circle.description == "Ad hoc"

      assert {:error, %Ecto.Changeset{}} =
               Circles.create_circle(scope_of(holder), %{name: ""})
    end
  end

  describe "судьбы приглашения" do
    test "pending → accepted: членство появляется" do
      holder = user_fixture()
      invitee = user_fixture()
      circle_id = create_circle!(holder)

      invitation_id = invite!(holder, circle_id, invitee)
      assert membership(invitation_id).state == "pending"

      accept!(invitee, circle_id, invitation_id)
      m = membership(invitation_id)
      assert m.state == "member"
      assert m.resolved_at
    end

    test "pending → declined: членства нет, круг видим отклонившему" do
      holder = user_fixture()
      invitee = user_fixture()
      circle_id = create_circle!(holder)

      invitation_id = invite!(holder, circle_id, invitee)
      {:ok, _} = Circles.decline_invitation(scope_of(invitee), invitation_id, v(circle_id))

      assert membership(invitation_id).state == "declined"
      assert Circles.for_user(scope_of(invitee)).member_of == []
      assert Circles.visible?(scope_of(invitee), circle_id)
    end

    test "выход гасит членство; круг остаётся видимым вышедшему" do
      holder = user_fixture()
      invitee = user_fixture()
      circle_id = create_circle!(holder)

      invitation_id = invite!(holder, circle_id, invitee)
      accept!(invitee, circle_id, invitation_id)
      {:ok, _} = Circles.leave(scope_of(invitee), circle_id, v(circle_id))

      assert membership(invitation_id).state == "left"
      assert Circles.for_user(scope_of(invitee)).member_of == []
      assert Circles.visible?(scope_of(invitee), circle_id)
    end

    test "повторное приглашение после отклонения — новое приглашение со своей судьбой" do
      holder = user_fixture()
      invitee = user_fixture()
      circle_id = create_circle!(holder)

      first = invite!(holder, circle_id, invitee)
      {:ok, _} = Circles.decline_invitation(scope_of(invitee), first, v(circle_id))

      second = invite!(holder, circle_id, invitee)
      assert second != first
      accept!(invitee, circle_id, second)

      assert membership(first).state == "declined"
      assert membership(second).state == "member"
    end

    test "повторное приглашение после выхода допустимо" do
      holder = user_fixture()
      invitee = user_fixture()
      circle_id = create_circle!(holder)

      first = invite!(holder, circle_id, invitee)
      accept!(invitee, circle_id, first)
      {:ok, _} = Circles.leave(scope_of(invitee), circle_id, v(circle_id))

      second = invite!(holder, circle_id, invitee)
      accept!(invitee, circle_id, second)

      assert membership(second).state == "member"
      assert [%{circle: %{circle_id: ^circle_id}}] = Circles.for_user(scope_of(invitee)).member_of
    end

    test "ответить может только приглашённый, и только пока pending" do
      holder = user_fixture()
      invitee = user_fixture()
      outsider = user_fixture()
      circle_id = create_circle!(holder)

      invitation_id = invite!(holder, circle_id, invitee)

      assert {:error, :not_allowed} =
               Circles.accept_invitation(scope_of(outsider), invitation_id, v(circle_id))

      accept!(invitee, circle_id, invitation_id)

      assert {:error, :not_allowed} =
               Circles.decline_invitation(scope_of(invitee), invitation_id, v(circle_id))

      assert {:error, :invitation_not_found} =
               Circles.accept_invitation(scope_of(invitee), Ecto.UUID.generate(), 0)
    end
  end

  describe "права приглашения" do
    test "приглашать может только держатель — член не может (переадресации нет)" do
      holder = user_fixture()
      member = user_fixture()
      third = user_fixture()
      circle_id = create_circle!(holder)

      invitation_id = invite!(holder, circle_id, member)
      accept!(member, circle_id, invitation_id)

      assert {:error, :not_allowed} =
               Circles.invite(scope_of(member), circle_id, v(circle_id), third.id)
    end

    test "нельзя пригласить держателя, члена и уже приглашённого; после отказа — можно" do
      holder = user_fixture()
      invitee = user_fixture()
      circle_id = create_circle!(holder)

      assert {:error, :not_allowed} =
               Circles.invite(scope_of(holder), circle_id, v(circle_id), holder.id)

      invitation_id = invite!(holder, circle_id, invitee)

      assert {:error, :already_invited} =
               Circles.invite(scope_of(holder), circle_id, v(circle_id), invitee.id)

      accept!(invitee, circle_id, invitation_id)

      assert {:error, :already_in_circle} =
               Circles.invite(scope_of(holder), circle_id, v(circle_id), invitee.id)
    end

    test "кандидаты: без держателя, членов и pending; отклонившие и вышедшие остаются" do
      holder = user_fixture()
      member = user_fixture()
      declined = user_fixture()
      outsider = user_fixture()
      circle_id = create_circle!(holder)

      invitation_id = invite!(holder, circle_id, member)
      accept!(member, circle_id, invitation_id)

      declined_inv = invite!(holder, circle_id, declined)
      {:ok, _} = Circles.decline_invitation(scope_of(declined), declined_inv, v(circle_id))

      candidate_ids = Circles.invite_candidates(scope_of(holder), circle_id) |> Enum.map(& &1.id)

      refute holder.id in candidate_ids
      refute member.id in candidate_ids
      assert declined.id in candidate_ids
      assert outsider.id in candidate_ids
    end

    test "выйти может только текущий член" do
      holder = user_fixture()
      outsider = user_fixture()
      circle_id = create_circle!(holder)

      assert {:error, :not_allowed} = Circles.leave(scope_of(outsider), circle_id, v(circle_id))
      assert {:error, :not_allowed} = Circles.leave(scope_of(holder), circle_id, v(circle_id))
    end
  end

  describe "optimistic concurrency" do
    test "устаревшая версия — version_conflict" do
      holder = user_fixture()
      invitee = user_fixture()
      circle_id = create_circle!(holder)

      stale = v(circle_id)
      invite!(holder, circle_id, invitee)

      assert {:error, :version_conflict} =
               Circles.invite(scope_of(holder), circle_id, stale, user_fixture().id)
    end
  end

  describe "видимость круга" do
    test "непричастному круг неотличим от несуществующего" do
      holder = user_fixture()
      outsider = user_fixture()
      circle_id = create_circle!(holder)

      refute Circles.visible?(scope_of(outsider), circle_id)
      assert Circles.circle_view(scope_of(outsider), circle_id) == nil
      assert Circles.circle_view(scope_of(outsider), Ecto.UUID.generate()) == nil

      page = Circles.for_user(scope_of(outsider))
      assert page.held == []
      assert page.member_of == []
      assert page.invitations == []
    end

    test "член видит держателя и полный состав с судьбами" do
      holder = user_fixture()
      member = user_fixture()
      declined = user_fixture()
      pending = user_fixture()
      circle_id = create_circle!(holder)

      member_inv = invite!(holder, circle_id, member)
      accept!(member, circle_id, member_inv)

      declined_inv = invite!(holder, circle_id, declined)
      {:ok, _} = Circles.decline_invitation(scope_of(declined), declined_inv, v(circle_id))

      invite!(holder, circle_id, pending)

      %{circle: circle, memberships: memberships} =
        Circles.circle_view(scope_of(member), circle_id)

      assert circle.holder_id == holder.id

      fates = Map.new(memberships, &{&1.user_id, &1.state})
      assert fates[member.id] == "member"
      assert fates[declined.id] == "declined"
      assert fates[pending.id] == "pending"
    end

    test "отклонивший и вышедший видят круг — звали, знали" do
      holder = user_fixture()
      left_user = user_fixture()
      circle_id = create_circle!(holder)

      invitation_id = invite!(holder, circle_id, left_user)
      accept!(left_user, circle_id, invitation_id)
      {:ok, _} = Circles.leave(scope_of(left_user), circle_id, v(circle_id))

      assert %{circle: _, memberships: _} = Circles.circle_view(scope_of(left_user), circle_id)
    end
  end

  describe "изоляция от задачного журнала" do
    test "события кругов не попадают в задачный журнал и его API" do
      holder = user_fixture()
      invitee = user_fixture()

      cursor =
        case Journal.events_after(0, 100_000) do
          [] -> 0
          events -> List.last(events).event_id
        end

      circle_id = create_circle!(holder)
      invitation_id = invite!(holder, circle_id, invitee)
      accept!(invitee, circle_id, invitation_id)
      {:ok, _} = Circles.leave(scope_of(invitee), circle_id, v(circle_id))

      # The task journal (the public contract) saw nothing.
      assert Journal.events_after(cursor, 100) == []
      assert Journal.events_after(scope_of(holder), cursor, 100) == []
      assert Journal.task_events(circle_id) == []
    end

    test "круги не влияют на видимость задач" do
      holder = user_fixture()
      member = user_fixture()

      {:ok, [created, _]} =
        Coordination.create_task(scope_of(holder), %{title: "Закрита задача"})

      circle_id = create_circle!(holder)
      invitation_id = invite!(holder, circle_id, member)
      accept!(member, circle_id, invitation_id)

      # Circle membership creates no involvement in the holder's tasks.
      refute Visibility.visible?(scope_of(member), created.task_id)
      assert Sponte.Board.task_view(scope_of(member), created.task_id) == nil
    end
  end

  describe "append-only" do
    test "журнал кругов не изменяется и не чистится" do
      holder = user_fixture()
      circle_id = create_circle!(holder)

      [event] = Circles.Journal.circle_events(circle_id)

      assert_raise Postgrex.Error, ~r/append-only/, fn ->
        Repo.update_all(
          from(e in Circles.Event, where: e.event_id == ^event.event_id),
          set: [type: "circle_left"]
        )
      end

      assert_raise Postgrex.Error, ~r/append-only/, fn ->
        Repo.delete_all(from(e in Circles.Event, where: e.event_id == ^event.event_id))
      end
    end
  end
end
