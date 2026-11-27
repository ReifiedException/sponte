# async: false — the journal advisory lock taken inside a sandbox
# transaction is held until the end of the test.
defmodule SponteWeb.OverviewLiveTest do
  use SponteWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Sponte.AccountsFixtures

  alias Sponte.{Accounts, Coordination, Journal}
  alias Sponte.Accounts.Scope

  setup :register_and_log_in_user

  defp scope_of(user), do: Scope.for_user(user)

  defp v(task_id), do: Journal.current_version(task_id)

  defp create_task!(user, attrs) do
    {:ok, [created, _]} =
      Coordination.create_task(scope_of(user), Map.merge(%{title: "Задача"}, attrs))

    created.task_id
  end

  defp step_in!(user, task_id) do
    {:ok, _} = Coordination.step_in(scope_of(user), task_id, v(task_id))
    :ok
  end

  defp observe!(user, task_id) do
    {:ok, _} = Coordination.observe(scope_of(user), task_id, v(task_id))
    :ok
  end

  # Backdates the task's last activity: occurred_at rides in the attrs,
  # the projector's activity bump takes the latest event's value.
  defp quiet_since!(user, task_id, days_ago) do
    {:ok, _} =
      Coordination.extend_scope(scope_of(user), task_id, v(task_id), %{
        description: "останній рух",
        occurred_at: DateTime.add(DateTime.utc_now(), -days_ago * 86_400, :second)
      })

    :ok
  end

  # The viewer observes every task before backdating: the overview is a
  # personal subgraph since 020, and the observe event must not spoil
  # the cooling/cold ages.
  defp seed_states!(worker, viewer) do
    stalled = create_task!(worker, %{title: "Договір стоїть"})
    step_in!(worker, stalled)
    observe!(viewer, stalled)

    {:ok, _} =
      Coordination.declare_waiting(scope_of(worker), stalled, v(stalled), %{
        on: "external",
        description: "відповідь юристів"
      })

    cooling = create_task!(worker, %{title: "Інструкції остигають"})
    step_in!(worker, cooling)
    observe!(viewer, cooling)
    quiet_since!(worker, cooling, 6)

    cold = create_task!(worker, %{title: "Аудит охолов"})
    step_in!(worker, cold)
    observe!(viewer, cold)
    quiet_since!(worker, cold, 12)

    moving = create_task!(worker, %{title: "Прайс рухається"})
    step_in!(worker, moving)
    observe!(viewer, moving)

    %{stalled: stalled, cooling: cooling, cold: cold, moving: moving}
  end

  test "группы в заданном порядке, пустые скрыты, строки ведут на задачи", %{
    conn: conn,
    user: user
  } do
    worker = user_fixture()
    tasks = seed_states!(worker, user)

    {:ok, _lv, html} = live(conn, ~p"/overview")

    # group order: stalled -> cooling -> cold -> moving
    positions =
      for heading <- ["Стоїть", "Остигає", "Охолола", "Рухається"] do
        assert html =~ heading
        {pos, _len} = :binary.match(html, heading)
        pos
      end

    assert positions == Enum.sort(positions)

    # no completed tasks — the empty group is not rendered
    refute html =~ "group-completed"

    # the stalled row names what it waits for
    assert html =~ "відповідь юристів"

    # rows link to task pages
    for {_key, task_id} <- tasks do
      assert html =~ ~s(href="/tasks/#{task_id}")
    end

    refute_borrowed_classes(html)
  end

  test "новое событие обновляет вид без перезагрузки", %{conn: conn, user: user} do
    {:ok, lv, html} = live(conn, ~p"/overview")
    refute html =~ "Новонароджена задача"

    # the viewer's own new task: its requester observes it since birth
    create_task!(user, %{title: "Новонароджена задача"})

    assert render(lv) =~ "Новонароджена задача"

    refute_borrowed_classes(render(lv))
  end

  describe "граф (011)" do
    defp link!(user, task_id, other_task_id, kind) do
      {:ok, _} =
        Coordination.link_tasks(
          scope_of(user),
          task_id,
          v(task_id),
          other_task_id,
          kind,
          "needs_other"
        )

      :ok
    end

    test "переключение список ↔ граф и прямой заход; узлы-ссылки; несвязанные — отдельным рядом",
         %{conn: conn, user: user} do
      dependent = create_task!(user, %{title: "Залежна"})
      required = create_task!(user, %{title: "Потрібна"})
      loner = create_task!(user, %{title: "Самотня"})
      step_in!(user, dependent)
      link!(user, dependent, required, "hard")

      # the list is the default; one click switches to the graph
      {:ok, lv, html} = live(conn, ~p"/overview")
      assert html =~ "group-moving"
      refute html =~ "graph-linked"

      html = lv |> element("a", "Граф") |> render_click()
      assert html =~ "graph-linked"
      assert html =~ ~s{marker-end="url(#arrow)"}

      # a direct visit to the graph works too
      {:ok, _lv, html} = live(conn, ~p"/overview/graph")
      assert html =~ "graph-linked"

      # nodes link to task pages; the unlinked task sits in its own row
      assert html =~ ~s(href="/tasks/#{dependent}")
      assert html =~ ~s(href="/tasks/#{required}")
      [_, unlinked_part] = String.split(html, "graph-unlinked")
      assert unlinked_part =~ "Поки поза звʼязками"
      assert unlinked_part =~ ~s(href="/tasks/#{loner}")

      # legend comes from the vocabulary
      assert html =~ "Суцільна стрілка"
      assert html =~ "Пунктир"

      refute_borrowed_classes(render(lv))
    end

    test "soft-ребро — пунктир с полым маркером, не спутать с hard", %{conn: conn, user: user} do
      one = create_task!(user, %{title: "Одна"})
      other = create_task!(user, %{title: "Інша"})
      step_in!(user, one)
      link!(user, one, other, "soft")

      {:ok, _lv, html} = live(conn, ~p"/overview/graph")

      assert html =~ "gedge soft"
      assert html =~ ~s{marker-end="url(#arrow-soft)"}
      refute html =~ ~s{marker-end="url(#arrow)"}

      refute_borrowed_classes(html)
    end

    test "новое событие меняет граф без перезагрузки", %{conn: conn, user: user} do
      one = create_task!(user, %{title: "Одна"})
      other = create_task!(user, %{title: "Інша"})
      step_in!(user, one)

      {:ok, lv, html} = live(conn, ~p"/overview/graph")
      refute html =~ "graph-linked"

      link!(user, one, other, "hard")

      html = render(lv)
      assert html =~ "graph-linked"
      assert html =~ ~s{marker-end="url(#arrow)"}

      refute_borrowed_classes(render(lv))
    end
  end

  describe "видимость (020)" do
    test "виден только свой подграф; связь через границу — заглушка без заголовка", %{
      conn: conn,
      user: user
    } do
      author = user_fixture()
      mine = create_task!(user, %{title: "Оффер кандидату"})
      hidden = create_task!(author, %{title: "Погодження вилки"})
      _unrelated = create_task!(author, %{title: "Стороння задача"})
      step_in!(user, mine)
      link!(user, mine, hidden, "hard")

      {:ok, _lv, html} = live(conn, ~p"/overview")
      assert html =~ "Оффер кандидату"
      refute html =~ "Погодження вилки"
      refute html =~ "Стороння задача"

      {:ok, _lv, html} = live(conn, ~p"/overview/graph")
      # the fact of the connection is drawn; the title and the click are not
      assert html =~ "graph-linked"
      assert html =~ ~s{marker-end="url(#arrow)"}
      assert html =~ "поза вашим колом"
      refute html =~ "Погодження вилки"
      refute html =~ ~s(href="/tasks/#{hidden}")

      # The stub must actually render: its state class may not be
      # `hidden`, which Tailwind turns into `display: none` (task 025).
      tree = LazyHTML.from_fragment(html)
      assert tree |> LazyHTML.query("svg.graph rect.gnode.outside") |> Enum.count() == 1
      assert tree |> LazyHTML.query("svg.graph text.glabel.outside") |> Enum.count() == 1
      assert tree |> LazyHTML.query("svg.graph .hidden") |> Enum.count() == 0

      refute_borrowed_classes(html)
    end
  end

  test "словарь: uk без сырых ключей; переключение языка работает", %{conn: conn, user: user} do
    {:ok, _lv, html} = live(conn, ~p"/overview")

    assert html =~ "Спільна картина"

    for raw <- ["The whole picture", "Stalled", "Gone cold", "No tasks yet"] do
      refute html =~ raw
    end

    {:ok, _user} = Accounts.update_user_language(user, "ru")
    {:ok, _lv, html} = live(conn, ~p"/overview")
    assert html =~ "Вся картина"

    refute_borrowed_classes(html)
  end

  # The instance kind is boot-time application config; the test sets it
  # for its own duration only (the module is async: false).
  defp put_instance_kind(kind) do
    original = Application.get_env(:sponte, :instance_kind)
    Application.put_env(:sponte, :instance_kind, kind)
    on_exit(fn -> Application.put_env(:sponte, :instance_kind, original) end)
  end

  defp subtitle_text(html) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("p.sub")
    |> LazyHTML.text()
    |> String.trim()
  end

  describe "подзаголовок и вид инстанса (026)" do
    test "demo: подпись словаря после даты — в списке и в графе", %{conn: conn} do
      put_instance_kind(:demo)

      for path <- [~p"/overview", ~p"/overview/graph"] do
        {:ok, _lv, html} = live(conn, path)
        assert subtitle_text(html) =~ ~r/^\S.* · демо-дані$/
      end
    end

    test "не задан: только дата, без разделителя — в списке и в графе", %{conn: conn} do
      put_instance_kind(nil)

      for path <- [~p"/overview", ~p"/overview/graph"] do
        {:ok, _lv, html} = live(conn, path)
        sub = subtitle_text(html)
        assert sub != ""
        refute sub =~ "·"
        refute sub =~ "демо"
      end
    end
  end
end
