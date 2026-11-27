# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test.
defmodule Sponte.DemoSeedTest do
  use Sponte.DataCase, async: false

  import Ecto.Query
  import Sponte.AccountsFixtures

  alias Sponte.Accounts.Scope
  alias Sponte.Accounts.User
  alias Sponte.{Board, DemoSeed, Notifications, Repo}
  alias Sponte.Journal.Event

  # The owner must not live at example.com — that domain marks the mocks.
  defp owner_fixture, do: user_fixture(%{email: "vlasnyk#{System.unique_integer()}@example.org"})

  defp drain_mailbox do
    receive do
      {:email, _} -> drain_mailbox()
    after
      0 -> :ok
    end
  end

  test "доска владельца: все четыре зоны непусты, все состояния представлены" do
    owner = owner_fixture()
    assert {:ok, summary} = DemoSeed.run(owner.email)
    assert summary.people == 8
    assert summary.tasks == 13

    board = Board.for_user(Scope.for_user(owner))
    refute board.doing == []
    refute board.waiting == []
    refute board.invited == []
    refute board.observing == []

    states =
      (board.doing ++ board.observing) |> Enum.map(& &1.picture.state) |> MapSet.new()

    for state <- [:moving, :waiting, :cooling, :cold] do
      assert state in states, "state #{state} is missing from the owner's board"
    end

    # the full scenario reached the journal: completion, reopening,
    # both exit forms, links and an invitation
    types = from(e in Event, select: e.type, distinct: true) |> Repo.all() |> MapSet.new()

    for type <-
          ~w(completed reopened role_changed participation_left invited linked waiting commented) do
      assert type in types, "event type #{type} was not seeded"
    end
  end

  test "видимость по причастности (020): каждый персонаж видит свой осмысленный подграф" do
    owner = owner_fixture()
    assert {:ok, _} = DemoSeed.run(owner.email)

    # the owner is involved in 8 of the 13 tasks (participation in six,
    # observing two, one pending invitation) — the overview shows
    # exactly those, not the whole system
    owner_entries =
      Board.overview(Scope.for_user(owner)) |> Enum.flat_map(fn {_state, e} -> e end)

    assert length(owner_entries) == 8

    # every mock sees at least their own work and nobody sees all 13:
    # the whole picture is a union of personal subgraphs
    mocks = Repo.all(from(u in User, where: like(u.email, "%@example.com")))

    for mock <- mocks do
      entries = Board.overview(Scope.for_user(mock)) |> Enum.flat_map(fn {_state, e} -> e end)
      assert entries != [], "#{mock.name} sees nothing"
      assert length(entries) < 13, "#{mock.name} sees everything"
    end

    # the seeded cluster demonstrates the boundary: the owner is in the
    # backup task (t3) linked softly to the hosting move (t4) he is not
    # in — the link comes back, the graph will draw it as a stub; the
    # hard link t4→t5 lies entirely beyond his circle and does not
    assert [%{kind: :soft}] = Board.overview_links(Scope.for_user(owner))
  end

  test "повторный прогон — отказ, без дублей" do
    owner = owner_fixture()
    assert {:ok, _} = DemoSeed.run(owner.email)

    mocks_after_first =
      Repo.aggregate(from(u in User, where: like(u.email, "%@example.com")), :count)

    assert {:error, :already_seeded} = DemoSeed.run(owner.email)

    assert Repo.aggregate(from(u in User, where: like(u.email, "%@example.com")), :count) ==
             mocks_after_first
  end

  test "нет владельца — отказ с внятной ошибкой, ничего не посеяно" do
    assert {:error, {:owner_not_found, "nemaie@example.org"}} =
             DemoSeed.run("nemaie@example.org")

    assert Repo.aggregate(Event, :count, :event_id) == 0
  end

  test "потребитель уведомлений съедает засеянную пачку; владельцу — приглашение и «ждут вас»" do
    owner = owner_fixture()
    assert {:ok, summary} = DemoSeed.run(owner.email)

    drain_mailbox()
    assert Notifications.deliver_immediate() == summary.events

    {to_owner, to_mocks} =
      collect_emails()
      |> Enum.split_with(fn email ->
        Enum.any?(email.to, fn {_name, address} -> address == owner.email end)
      end)

    # exactly two emails to the real owner: the wait and the invitation
    subjects = Enum.map(to_owner, & &1.subject)
    assert length(to_owner) == 2
    assert Enum.any?(subjects, &(&1 =~ "чекає"))
    assert Enum.any?(subjects, &(&1 =~ "запрошує"))

    # everything else aims at undeliverable RFC 2606 addresses
    for email <- to_mocks, {_name, address} <- email.to do
      assert String.ends_with?(address, "@example.com")
    end
  end

  defp collect_emails(acc \\ []) do
    receive do
      {:email, email} -> collect_emails([email | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
