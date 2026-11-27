defmodule SponteWeb.OverviewGraphTest do
  use ExUnit.Case, async: true

  alias SponteWeb.OverviewGraph

  defp entry(id, title, state \\ :moving) do
    %{task: %{task_id: id, title: title}, picture: %{state: state}}
  end

  defp hard(needed_by, depends_on),
    do: %{needed_by: needed_by, depends_on: depends_on, kind: :hard}

  defp soft(a, b), do: %{needed_by: a, depends_on: b, kind: :soft}

  test "hard-цепочка раскладывается по колонкам: требуемая левее зависимой" do
    entries = [entry("a", "Залежна"), entry("b", "Посередині"), entry("c", "Фундамент")]
    links = [hard("a", "b"), hard("b", "c")]

    %{nodes: nodes, edges: edges} = OverviewGraph.build(entries, links)
    at = Map.new(nodes, &{&1.id, &1})

    # a needs b needs c: columns c < b < a
    assert at["c"].x < at["b"].x
    assert at["b"].x < at["a"].x

    # a hard edge points left: it starts at the dependent's left side
    # and ends at the required task's right side
    [e_ab, e_bc] = Enum.sort_by(edges, & &1.x1, :desc)
    assert e_ab.x1 == at["a"].x
    assert e_ab.x2 == at["b"].x + OverviewGraph.node_w()
    assert e_bc.x1 == at["b"].x
    assert e_bc.x2 == at["c"].x + OverviewGraph.node_w()
  end

  test "soft-ребро — без колонок и направления; задачи без связей — отдельной сеткой" do
    entries = [
      entry("a", "Одна"),
      entry("b", "Інша"),
      entry("x", "Осторонь"),
      entry("y", "Теж осторонь")
    ]

    links = [soft("a", "b")]

    graph = OverviewGraph.build(entries, links)

    assert Enum.map(graph.nodes, & &1.id) |> Enum.sort() == ["a", "b"]
    assert [%{kind: :soft}] = graph.edges
    assert Enum.map(graph.unlinked.nodes, & &1.id) |> Enum.sort() == ["x", "y"]
  end

  test "раскладка детерминирована при одинаковом входе" do
    entries = [
      entry("a", "Перша"),
      entry("b", "Друга", :waiting),
      entry("c", "Третя", :cold),
      entry("d", "Четверта")
    ]

    links = [hard("a", "b"), soft("c", "a")]

    assert OverviewGraph.build(entries, links) == OverviewGraph.build(entries, links)

    # a different arrival order of the same entries yields the same picture
    assert OverviewGraph.build(Enum.reverse(entries), Enum.reverse(links)) ==
             OverviewGraph.build(entries, links)
  end

  test "длинное название обрезается, полное остаётся для tooltip; состояние доходит до узла" do
    long = "Дуже довга назва задачі, що не влазить"
    [node] = OverviewGraph.build([entry("a", long, :cooling)], []).unlinked.nodes

    assert node.state == :cooling
    assert node.full_title == long
    assert String.ends_with?(node.title, "…")
    assert String.length(node.title) <= 20
  end
end
