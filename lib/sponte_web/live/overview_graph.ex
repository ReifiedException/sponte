defmodule SponteWeb.OverviewGraph do
  @moduledoc """
  Deterministic server-side layout for the team view's graph (011).
  Pure functions: overview entries plus links in, node and edge
  coordinates out. No JS, no randomness — identical input always
  yields identical geometry, so tests are stable and live re-renders
  do not jiggle the picture.

  Nodes are tasks and edges are links — never people; that boundary
  is the concept's hard line, not a styling choice. A link whose other
  end the viewer does not see gets a stub node (`state: :hidden`, no
  title): the fact of the connection without its content
  (docs/visibility.md).

  Layout: connected components stack top to bottom (ordered by their
  smallest task id). Inside a component the column is the length of
  the longest hard chain below the task — a required task sits left
  of its dependents, so a hard edge always points left at what must
  finish first. Rows follow title order. Tasks without links are laid
  out as a separate compact grid (`unlinked`), not orphan nodes on
  the canvas.
  """

  @node_w 172
  @node_h 36
  @gap_x 64
  @gap_y 22
  @pad 10
  @row_cols 4
  @label_max 20

  @doc """
  `entries` — `%{task, picture}` as `Board.overview/2` yields them;
  `links` — `Board.overview_links/1`. Returns
  `%{nodes, edges, width, height, unlinked}` where `unlinked` is its
  own `%{nodes, width, height}` grid; coordinates are SVG pixels.
  """
  def build(entries, links) do
    by_id = Map.new(entries, &{&1.task.task_id, &1})

    # Sorted so the arrival order of links never changes the output.
    links =
      links
      |> Enum.filter(&(Map.has_key?(by_id, &1.needed_by) or Map.has_key?(by_id, &1.depends_on)))
      |> Enum.sort()

    # A link across the visibility boundary is a fact without a title
    # (docs/visibility.md): the invisible end becomes a stub node —
    # `state: :hidden`, no title — and the template renders it without
    # a link or a tooltip.
    stubs =
      links
      |> Enum.flat_map(&[&1.needed_by, &1.depends_on])
      |> Enum.uniq()
      |> Enum.reject(&Map.has_key?(by_id, &1))
      |> Enum.map(&%{task: %{task_id: &1, title: ""}, picture: %{state: :hidden}})

    entries = entries ++ stubs

    linked_ids = links |> Enum.flat_map(&[&1.needed_by, &1.depends_on]) |> MapSet.new()
    {linked, unlinked} = Enum.split_with(entries, &MapSet.member?(linked_ids, &1.task.task_id))

    {nodes, width, height} = place_linked(linked, links)
    by_node = Map.new(nodes, &{&1.id, &1})

    edges =
      Enum.map(links, fn link ->
        from = Map.fetch!(by_node, link.needed_by)
        to = Map.fetch!(by_node, link.depends_on)
        edge(from, to, link.kind)
      end)

    %{
      nodes: nodes,
      edges: edges,
      width: width,
      height: height,
      unlinked: place_grid(unlinked)
    }
  end

  def node_w, do: @node_w
  def node_h, do: @node_h

  # -- Linked part -----------------------------------------------------------

  defp place_linked([], _links), do: {[], 0, 0}

  defp place_linked(entries, links) do
    ids = Enum.map(entries, & &1.task.task_id)
    comps = components(ids, links)
    depths = hard_depths(links)
    by_id = Map.new(entries, &{&1.task.task_id, &1})

    {nodes, height} =
      Enum.reduce(comps, {[], @pad}, fn comp, {acc, y_off} ->
        columns =
          comp
          |> Enum.map(&{Map.get(depths, &1, 0), by_id[&1]})
          |> Enum.group_by(fn {depth, _e} -> depth end, fn {_d, e} -> e end)

        rows_tall = columns |> Map.values() |> Enum.map(&length/1) |> Enum.max()

        nodes =
          for {depth, col_entries} <- Enum.sort_by(columns, &elem(&1, 0)),
              {entry, row} <- col_entries |> sort_entries() |> Enum.with_index() do
            node(entry, @pad + depth * (@node_w + @gap_x), y_off + row * (@node_h + @gap_y))
          end

        {acc ++ nodes, y_off + rows_tall * (@node_h + @gap_y)}
      end)

    max_depth = depths |> Map.values() |> Enum.max(fn -> 0 end)
    width = 2 * @pad + (max_depth + 1) * @node_w + max_depth * @gap_x
    {nodes, width, height - @gap_y + @pad}
  end

  # Connected components over all links, undirected; ordered by their
  # smallest member id, members ordered too — determinism by sorting.
  defp components(ids, links) do
    neighbours =
      Enum.reduce(links, %{}, fn l, acc ->
        acc
        |> Map.update(l.needed_by, [l.depends_on], &[l.depends_on | &1])
        |> Map.update(l.depends_on, [l.needed_by], &[l.needed_by | &1])
      end)

    {comps, _seen} =
      ids
      |> Enum.sort()
      |> Enum.reduce({[], MapSet.new()}, fn id, {comps, seen} ->
        if MapSet.member?(seen, id) do
          {comps, seen}
        else
          comp = reach([id], neighbours, MapSet.new()) |> MapSet.to_list() |> Enum.sort()
          {[comp | comps], MapSet.union(seen, MapSet.new(comp))}
        end
      end)

    Enum.reverse(comps)
  end

  defp reach([], _neighbours, seen), do: seen

  defp reach([id | rest], neighbours, seen) do
    if MapSet.member?(seen, id) do
      reach(rest, neighbours, seen)
    else
      reach(Map.get(neighbours, id, []) ++ rest, neighbours, MapSet.put(seen, id))
    end
  end

  # Column per task: the longest hard chain below it. Hard links form a
  # DAG (the projector rejects cycles), so plain memoized recursion.
  defp hard_depths(links) do
    hard = Enum.filter(links, &(&1.kind == :hard))
    needs = Enum.group_by(hard, & &1.needed_by, & &1.depends_on)

    Enum.reduce(Map.keys(needs), %{}, fn id, memo -> depth_of(id, needs, memo) |> elem(1) end)
  end

  defp depth_of(id, needs, memo) do
    case memo do
      %{^id => depth} ->
        {depth, memo}

      _ ->
        {depth, memo} =
          needs
          |> Map.get(id, [])
          |> Enum.reduce({-1, memo}, fn required, {best, memo} ->
            {d, memo} = depth_of(required, needs, memo)
            {max(best, d), memo}
          end)

        {depth + 1, Map.put(memo, id, depth + 1)}
    end
  end

  # Both kinds point at the depended-on task (hard: what must finish
  # first; soft: whose result this one uses — the concept's directed
  # reading, 015). The line runs border to border so the arrowhead is
  # visible: horizontally when the columns differ, vertically when the
  # nodes share a column.
  defp edge(from, to, kind) do
    {x1, y1, x2, y2} =
      cond do
        from.x > to.x + @node_w ->
          {from.x, from.y + @node_h / 2, to.x + @node_w, to.y + @node_h / 2}

        to.x > from.x + @node_w ->
          {from.x + @node_w, from.y + @node_h / 2, to.x, to.y + @node_h / 2}

        from.y <= to.y ->
          {from.x + @node_w / 2, from.y + @node_h, to.x + @node_w / 2, to.y}

        true ->
          {from.x + @node_w / 2, from.y, to.x + @node_w / 2, to.y + @node_h}
      end

    %{kind: kind, x1: x1, y1: y1, x2: x2, y2: y2}
  end

  # -- Unlinked row ----------------------------------------------------------

  defp place_grid(entries) do
    nodes =
      entries
      |> sort_entries()
      |> Enum.with_index()
      |> Enum.map(fn {entry, i} ->
        node(
          entry,
          @pad + rem(i, @row_cols) * (@node_w + @gap_x),
          @pad + div(i, @row_cols) * (@node_h + @gap_y)
        )
      end)

    rows = div(length(nodes) + @row_cols - 1, @row_cols)
    cols = min(length(nodes), @row_cols)

    %{
      nodes: nodes,
      width: 2 * @pad + max(cols, 0) * @node_w + max(cols - 1, 0) * @gap_x,
      height: 2 * @pad + rows * @node_h + max(rows - 1, 0) * @gap_y
    }
  end

  defp sort_entries(entries), do: Enum.sort_by(entries, &{&1.task.title, &1.task.task_id})

  defp node(%{task: task, picture: picture}, x, y) do
    %{
      id: task.task_id,
      x: x,
      y: y,
      title: trim(task.title),
      full_title: task.title,
      state: picture.state
    }
  end

  defp trim(title) do
    if String.length(title) > @label_max do
      String.slice(title, 0, @label_max - 1) <> "…"
    else
      title
    end
  end
end
