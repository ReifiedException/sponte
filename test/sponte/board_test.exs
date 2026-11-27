# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test; parallel tests of this
# module would block each other.
defmodule Sponte.BoardTest do
  use Sponte.DataCase, async: false

  import Sponte.AccountsFixtures

  alias Sponte.Accounts.Scope
  alias Sponte.{Board, Coordination, Journal}
  alias Sponte.Journal.TaskProjection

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

  defp wait!(user, task_id, attrs) do
    {:ok, _} = Coordination.declare_waiting(scope(user), task_id, v(task_id), attrs)
    :ok
  end

  defp complete!(user, task_id) do
    {:ok, _} = Coordination.complete_task(scope(user), task_id, v(task_id))
    :ok
  end

  # `now` shifted N days from the task's last activity, same time of
  # day — the calendar-day difference is exactly N.
  defp days_after(task_id, days) do
    Repo.get!(TaskProjection, task_id).last_activity_at
    |> DateTime.add(days * 86_400, :second)
  end

  describe "состояние задачи" do
    test "completed важнее любого другого состояния" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)
      complete!(worker, task_id)

      assert Board.picture(scope(owner), task_id, days_after(task_id, 20)).state == :completed
    end

    test "все активные ждут — waiting, даже при старой активности" do
      owner = user_fixture()
      w1 = user_fixture()
      w2 = user_fixture()
      task_id = create_task!(owner)
      step_in!(w1, task_id)
      step_in!(w2, task_id)
      wait!(w1, task_id, %{on: "external", description: "жду счёт"})
      wait!(w2, task_id, %{on: "external", description: "жду доступ"})

      assert Board.picture(scope(owner), task_id, days_after(task_id, 6)).state == :waiting
    end

    test "ждёт часть активных при старой активности — moving (решение развилки 2026-08-12)" do
      owner = user_fixture()
      w1 = user_fixture()
      w2 = user_fixture()
      task_id = create_task!(owner)
      step_in!(w1, task_id)
      step_in!(w2, task_id)
      wait!(w1, task_id, %{on: "external", description: "жду счёт"})

      assert Board.picture(scope(owner), task_id, days_after(task_id, 6)).state == :moving
    end

    test "границы остывания без ожиданий: день 4 — moving, день 5 — cooling, день 10 — cold" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)

      assert Board.picture(scope(owner), task_id, days_after(task_id, 4)).state == :moving
      assert Board.picture(scope(owner), task_id, days_after(task_id, 5)).state == :cooling
      assert Board.picture(scope(owner), task_id, days_after(task_id, 9)).state == :cooling
      assert Board.picture(scope(owner), task_id, days_after(task_id, 10)).state == :cold
    end

    test "нет активных: свежая активность — moving, старая — cooling" do
      owner = user_fixture()
      task_id = create_task!(owner)

      assert Board.picture(scope(owner), task_id, days_after(task_id, 0)).state == :moving
      assert Board.picture(scope(owner), task_id, days_after(task_id, 5)).state == :cooling
    end

    test "ожидание есть, активность старая — не cooling" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)
      wait!(worker, task_id, %{on: "external", description: "жду"})

      # the only active waits → :waiting, cooling never applies
      assert Board.picture(scope(owner), task_id, days_after(task_id, 7)).state == :waiting
    end
  end

  describe "картина задачи" do
    test "счётчики по ролям и ожиданиям, список ожиданий" do
      owner = user_fixture()
      observer2 = user_fixture()
      working = user_fixture()
      waiting = user_fixture()
      task_id = create_task!(owner)

      step_in!(observer2, task_id)
      {:ok, _} = Coordination.my_part_done(scope(observer2), task_id, v(task_id))
      step_in!(working, task_id)
      step_in!(waiting, task_id)
      wait!(waiting, task_id, %{on: "external", ref: "acc", description: "жду счёт"})

      p = Board.picture(scope(owner), task_id)

      assert p.state == :moving
      assert p.active_working == 1
      assert p.active_waiting == 1
      assert p.observers == 2
      assert [w] = p.waits
      assert w.user_id == waiting.id
      assert w.on == "external"
      assert w.description == "жду счёт"
      assert w.since

      task = Repo.get!(TaskProjection, task_id)
      assert p.last_activity_at == task.last_activity_at
    end

    test "архивная задача — nil" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)
      step_in!(worker, task_id)
      complete!(worker, task_id)
      {:ok, _} = Coordination.archive_task(scope(owner), task_id, v(task_id))

      assert Board.picture(scope(owner), task_id) == nil
    end
  end

  describe "pictures/3 — батч" do
    def count_query_event(_event, _measurements, _metadata, %{pid: pid, id: id}) do
      send(pid, {:query, id})
    end

    defp count_queries(fun) do
      handler_id = "board-query-count-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler_id,
        [:sponte, :repo, :query],
        &__MODULE__.count_query_event/4,
        %{pid: self(), id: handler_id}
      )

      result = fun.()
      :telemetry.detach(handler_id)
      {result, drain_queries(handler_id, 0)}
    end

    defp drain_queries(id, n) do
      receive do
        {:query, ^id} -> drain_queries(id, n + 1)
      after
        0 -> n
      end
    end

    test "пачка задач за не более двух запросов, без запроса на задачу" do
      owner = user_fixture()
      worker = user_fixture()

      task_ids =
        for title <- ~w(Одна Вторая Третья) do
          task_id = create_task!(owner, %{title: title})
          step_in!(worker, task_id)
          task_id
        end

      {pics, queries} = count_queries(fn -> Board.pictures(scope(owner), task_ids) end)

      assert map_size(pics) == 3
      assert Enum.all?(task_ids, &Map.has_key?(pics, &1))
      assert queries <= 2
    end
  end

  describe "личная доска" do
    test "четыре зоны: задача попадает ровно в свои" do
      me = user_fixture()
      colleague = user_fixture()
      requester = user_fixture()

      # doing, marked: a colleague waits on me
      t1 = create_task!(requester, %{title: "Ревью"})
      step_in!(me, t1)
      step_in!(colleague, t1)
      wait!(colleague, t1, %{on: "person", ref: me.id, description: "жду ревью"})

      # doing + waiting: my own declared wait
      t2 = create_task!(requester, %{title: "Выгрузка"})
      step_in!(me, t2)
      wait!(me, t2, %{on: "external", description: "жду доступ"})

      # invited
      t3 = create_task!(requester, %{title: "Консультация"})
      {:ok, _} = Coordination.invite(scope(requester), t3, v(t3), me.id, "нужен взгляд")

      # observing: created by me — I am its observer
      t4 = create_task!(me, %{title: "Моя заявка"})

      board = Board.for_user(scope(me))

      assert Enum.map(board.doing, & &1.task.task_id) |> Enum.sort() == Enum.sort([t1, t2])
      assert %{waited_on_by_me?: true} = Enum.find(board.doing, &(&1.task.task_id == t1))
      # my own wait is not someone waiting on me
      assert %{waited_on_by_me?: false} = Enum.find(board.doing, &(&1.task.task_id == t2))

      assert [w] = board.waiting
      assert w.task.task_id == t2
      assert w.waiting_on["description"] == "жду доступ"
      assert w.age_days == 0

      assert [i] = board.invited
      assert i.task.task_id == t3
      assert i.invited_by == requester.id
      assert i.context == "нужен взгляд"
      assert i.age_days == 0

      assert [o] = board.observing
      assert o.task.task_id == t4
      assert o.picture.state == :moving
    end

    test "doing: помеченные «ждут меня» — первыми" do
      me = user_fixture()
      colleague = user_fixture()
      requester = user_fixture()

      quiet = create_task!(requester, %{title: "Тихая"})
      step_in!(me, quiet)

      # older activity, but someone waits on me — must come first
      marked = create_task!(requester, %{title: "Ждут меня"})
      step_in!(me, marked)
      step_in!(colleague, marked)
      wait!(colleague, marked, %{on: "person", ref: me.id, description: "жду ответа"})

      {:ok, _} = Coordination.comment(scope(me), quiet, v(quiet), "свежее событие")

      board = Board.for_user(scope(me))
      assert Enum.map(board.doing, & &1.task.task_id) == [marked, quiet]
    end

    test "завершённая остаётся в observing, архивная исчезает отовсюду" do
      me = user_fixture()
      worker = user_fixture()

      task_id = create_task!(me, %{title: "Заявка"})
      step_in!(worker, task_id)
      complete!(worker, task_id)

      board = Board.for_user(scope(me))
      assert [o] = board.observing
      assert o.task.task_id == task_id
      assert o.picture.state == :completed

      {:ok, _} = Coordination.archive_task(scope(me), task_id, v(task_id))

      board = Board.for_user(scope(me))
      assert board == %{doing: [], waiting: [], invited: [], observing: []}
    end

    test "активный участник видит завершение на своей доске (решение №2)" do
      requester = user_fixture()
      worker = user_fixture()
      finisher = user_fixture()

      task_id = create_task!(requester)
      step_in!(worker, task_id)
      step_in!(finisher, task_id)
      wait!(worker, task_id, %{on: "external", description: "жду доступ"})
      complete!(finisher, task_id)

      board = Board.for_user(scope(worker))

      # the completed task stays in doing — the worker exits or reopens
      assert [%{task: %{task_id: ^task_id, open: false}}] = board.doing
      # ...but the wait inside a completed task is noise and is hidden
      assert board.waiting == []

      # leaving removes it from the board entirely
      {:ok, _} = Coordination.my_part_done(scope(worker), task_id, v(task_id), leave: true)
      assert Board.for_user(scope(worker)).doing == []
    end

    test "бывший участник не видит задачу в doing; оставшийся наблюдателем — видит в observing" do
      requester = user_fixture()
      gone = user_fixture()
      stayed = user_fixture()

      task_id = create_task!(requester)
      step_in!(gone, task_id)
      step_in!(stayed, task_id)

      {:ok, _} = Coordination.my_part_done(scope(gone), task_id, v(task_id), leave: true)
      {:ok, _} = Coordination.my_part_done(scope(stayed), task_id, v(task_id))

      assert Board.for_user(scope(gone)) ==
               %{doing: [], waiting: [], invited: [], observing: []}

      board = Board.for_user(scope(stayed))
      assert board.doing == []
      assert [%{task: %{task_id: ^task_id}}] = board.observing
    end

    test "возраст ожидания и приглашения считается от now" do
      me = user_fixture()
      requester = user_fixture()

      task_id = create_task!(requester)
      step_in!(me, task_id)
      wait!(me, task_id, %{on: "external", description: "жду"})

      t3 = create_task!(requester, %{title: "Зовут"})
      {:ok, _} = Coordination.invite(scope(requester), t3, v(t3), me.id)

      board = Board.for_user(scope(me), days_after(task_id, 3))

      assert [%{age_days: 3}] = board.waiting
      assert [%{age_days: 3}] = board.invited
    end
  end

  describe "командный вид — overview/2" do
    # Nudges the task's last activity to an exact moment: any command
    # accepting attrs carries occurred_at, and the projector's activity
    # bump takes the latest event's value.
    defp touch!(user, task_id, at) do
      {:ok, _} =
        Coordination.extend_scope(scope(user), task_id, v(task_id), %{
          description: "рух",
          occurred_at: at
        })

      :ok
    end

    test "пять групп в заданном порядке; cooling и cold раздельно" do
      worker = user_fixture()
      now = DateTime.utc_now()
      future = DateTime.add(now, 12 * 86_400, :second)

      t_cold = create_task!(worker, %{title: "Холодна"})

      t_cooling = create_task!(worker, %{title: "Остигає"})
      step_in!(worker, t_cooling)
      touch!(worker, t_cooling, DateTime.add(future, -6 * 86_400, :second))

      t_moving = create_task!(worker, %{title: "Рухається"})
      step_in!(worker, t_moving)
      touch!(worker, t_moving, DateTime.add(future, -3600, :second))

      t_waiting = create_task!(worker, %{title: "Стоїть"})
      step_in!(worker, t_waiting)

      wait!(worker, t_waiting, %{
        on: "external",
        description: "жду",
        occurred_at: DateTime.add(future, -2 * 86_400, :second)
      })

      t_completed = create_task!(worker, %{title: "Завершена"})
      step_in!(worker, t_completed)
      {:ok, _} = Coordination.complete_task(scope(worker), t_completed, v(t_completed))

      groups = Board.overview(scope(worker), future)

      assert Enum.map(groups, &elem(&1, 0)) == [:waiting, :cooling, :cold, :moving, :completed]

      by_state = Map.new(groups)
      assert [%{task: %{task_id: ^t_waiting}}] = by_state[:waiting]
      assert [%{task: %{task_id: ^t_cooling}}] = by_state[:cooling]
      assert [%{task: %{task_id: ^t_cold}}] = by_state[:cold]
      assert [%{task: %{task_id: ^t_moving}}] = by_state[:moving]
      assert [%{task: %{task_id: ^t_completed}}] = by_state[:completed]
    end

    test "сортировки: стоит — старое ожидание сверху, остывшие — давние сверху, движется и завершено — свежие сверху" do
      worker = user_fixture()
      other = user_fixture()
      now = DateTime.utc_now()
      future = DateTime.add(now, 20 * 86_400, :second)
      day = 86_400

      w_old = create_task!(worker, %{title: "Чекає давно"})
      step_in!(worker, w_old)
      wait!(worker, w_old, %{description: "а", occurred_at: DateTime.add(future, -5 * day)})

      w_new = create_task!(worker, %{title: "Чекає нещодавно"})
      step_in!(worker, w_new)
      wait!(worker, w_new, %{description: "б", occurred_at: DateTime.add(future, -2 * day)})

      c_stale = create_task!(worker, %{title: "Давно тихо"})
      step_in!(worker, c_stale)
      touch!(worker, c_stale, DateTime.add(future, -8 * day))

      c_fresh = create_task!(worker, %{title: "Тихо менше"})
      step_in!(worker, c_fresh)
      touch!(worker, c_fresh, DateTime.add(future, -6 * day))

      m_fresh = create_task!(worker, %{title: "Щойно рухалась"})
      step_in!(worker, m_fresh)
      touch!(worker, m_fresh, DateTime.add(future, -3600))

      m_older = create_task!(other, %{title: "Рухалась вчора"})
      step_in!(other, m_older)
      # the overview is worker's personal subgraph — they must observe
      # the stranger's task to see it; before the touch, so the observe
      # event does not spoil the activity age
      {:ok, _} = Coordination.observe(scope(worker), m_older, v(m_older))
      touch!(other, m_older, DateTime.add(future, -day))

      done_fresh = create_task!(worker, %{title: "Завершена щойно"})
      step_in!(worker, done_fresh)

      {:ok, _} =
        Coordination.complete_task(scope(worker), done_fresh, v(done_fresh), %{
          occurred_at: DateTime.add(future, -day)
        })

      done_older = create_task!(worker, %{title: "Завершена давно"})
      step_in!(worker, done_older)

      {:ok, _} =
        Coordination.complete_task(scope(worker), done_older, v(done_older), %{
          occurred_at: DateTime.add(future, -4 * day)
        })

      by_state = Map.new(Board.overview(scope(worker), future))

      assert Enum.map(by_state[:waiting], & &1.task.task_id) == [w_old, w_new]
      assert Enum.map(by_state[:cooling], & &1.task.task_id) == [c_stale, c_fresh]
      assert Enum.map(by_state[:moving], & &1.task.task_id) == [m_fresh, m_older]
      assert Enum.map(by_state[:completed], & &1.task.task_id) == [done_fresh, done_older]
    end

    test "архивные не показываются; пустые группы отсутствуют" do
      worker = user_fixture()

      task_id = create_task!(worker, %{title: "В архів"})
      step_in!(worker, task_id)
      {:ok, _} = Coordination.complete_task(scope(worker), task_id, v(task_id))
      {:ok, _} = Coordination.archive_task(scope(worker), task_id, v(task_id))

      assert Board.overview(scope(worker)) == []
    end

    test "now — параметр: одна задача проходит все температуры" do
      worker = user_fixture()
      task_id = create_task!(worker, %{title: "Температура"})

      assert [{:moving, _}] = Board.overview(scope(worker), days_after(task_id, 1))
      assert [{:cooling, _}] = Board.overview(scope(worker), days_after(task_id, 6))
      assert [{:cold, _}] = Board.overview(scope(worker), days_after(task_id, 12))
    end
  end

  describe "горизонт задачи — task_view/3 (017)" do
    defp estimate!(user, task_id, date) do
      {:ok, _} = Coordination.estimate(scope(user), task_id, v(task_id), date)
      :ok
    end

    test "максимум оценок активных + честный счёт без оценки; не хранится в картине" do
      owner = user_fixture()
      early = user_fixture()
      late = user_fixture()
      silent = user_fixture()
      task_id = create_task!(owner)
      step_in!(early, task_id)
      step_in!(late, task_id)
      step_in!(silent, task_id)

      near = Date.add(Date.utc_today(), 3)
      far = Date.add(Date.utc_today(), 10)
      estimate!(early, task_id, near)
      estimate!(late, task_id, far)

      tv = Board.task_view(scope(owner), task_id)

      assert tv.horizon == %{date: far, with_estimate: 2, without_estimate: 1}
      # the horizon lives on the task page only — the picture knows nothing
      refute Map.has_key?(tv.picture, :horizon)

      assert %{estimate_date: ^near, estimate_age_days: 0} =
               Enum.find(tv.participants, &(&1.user_id == early.id))
    end

    test "выход участника с самой поздней оценкой пересчитывает горизонт" do
      owner = user_fixture()
      stays = user_fixture()
      leaves = user_fixture()
      task_id = create_task!(owner)
      step_in!(stays, task_id)
      step_in!(leaves, task_id)

      near = Date.add(Date.utc_today(), 2)
      estimate!(stays, task_id, near)
      estimate!(leaves, task_id, Date.add(Date.utc_today(), 20))

      {:ok, _} = Coordination.my_part_done(scope(leaves), task_id, v(task_id))

      assert Board.task_view(scope(owner), task_id).horizon ==
               %{date: near, with_estimate: 1, without_estimate: 0}
    end

    test "нет оценок или нет активных — прогноза нет" do
      owner = user_fixture()
      worker = user_fixture()
      task_id = create_task!(owner)

      # no actives at all
      assert Board.task_view(scope(owner), task_id).horizon == nil

      # an active without an estimate is not a forecast either
      step_in!(worker, task_id)
      assert Board.task_view(scope(owner), task_id).horizon == nil
    end
  end

  describe "кандидаты на связь — link_candidates/2 (015)" do
    test "без самой задачи, уже связанных и архивных" do
      worker = user_fixture()

      current = create_task!(worker, %{title: "Поточна"})
      linked = create_task!(worker, %{title: "Пов'язана"})
      fresh = create_task!(worker, %{title: "Вільна"})
      archived = create_task!(worker, %{title: "Архівна"})
      step_in!(worker, current)
      step_in!(worker, archived)

      {:ok, _} =
        Coordination.link_tasks(scope(worker), current, v(current), linked, "hard", "needs_other")

      complete!(worker, archived)
      {:ok, _} = Coordination.archive_task(scope(worker), archived, v(archived))

      assert Enum.map(Board.link_candidates(scope(worker), current), & &1.task_id) == [fresh]
    end
  end

  describe "командный вид — overview_links/1" do
    test "hard/soft и направление доходят без потерь; связь с архивной скрыта" do
      worker = user_fixture()

      dependent = create_task!(worker, %{title: "Залежна"})
      required = create_task!(worker, %{title: "Потрібна"})
      related = create_task!(worker, %{title: "Сусідня"})
      step_in!(worker, dependent)
      step_in!(worker, related)

      {:ok, _} =
        Coordination.link_tasks(
          scope(worker),
          dependent,
          v(dependent),
          required,
          "hard",
          "needs_other"
        )

      {:ok, _} =
        Coordination.link_tasks(
          scope(worker),
          related,
          v(related),
          dependent,
          "soft",
          "needs_other"
        )

      links = Board.overview_links(scope(worker))

      assert %{needed_by: ^dependent, depends_on: ^required, kind: :hard} =
               Enum.find(links, &(&1.kind == :hard))

      assert %{needed_by: ^related, depends_on: ^dependent, kind: :soft} =
               Enum.find(links, &(&1.kind == :soft))

      # archiving one end hides its link but not the other one
      step_in!(worker, required)
      {:ok, _} = Coordination.complete_task(scope(worker), required, v(required))
      {:ok, _} = Coordination.archive_task(scope(worker), required, v(required))

      assert [%{kind: :soft}] = Board.overview_links(scope(worker))
    end
  end
end
