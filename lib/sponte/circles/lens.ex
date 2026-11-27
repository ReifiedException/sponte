defmodule Sponte.Circles.Lens do
  @moduledoc """
  The holder's lens (task 023, docs/org-lens.md "Суть" — «Линза»):
  the presence and temperature of circle members' tasks, for the
  circle's holder only.

  **A pure read.** No tables, no projections, no events of its own;
  nothing is ever written to the task journal or to `circle_events`.
  Reading the lens creates no involvement and leaves no trace — the
  trace appears with reasoned entry (task 024), which is an act, not a
  glance. There is no stored lens state and no cache: every read
  computes from the current projections, so membership non-monotonicity
  comes for free — a member who left is simply not in the next read.

  **Awareness, not right.** The right to see content still derives
  only from involvement (`Sponte.Board.Visibility`, untouched). Rows
  the holder is involved in carry the task; rows they are not carry
  only a state and an activity age — `Sponte.Board.temperatures/2` is
  shaped so nothing textual (titles, names, wait texts) and no task id
  can pass through. Rows are never linked across members: one task
  invisible to the holder with two circle members inside yields two
  independent anonymous rows.

  What the lens reads per current member (state `member`): their
  **active** participations in **open**, non-archived tasks. Watching
  is not shown (decision 2026-08-22 — conservative to the 022 consent
  wording "see what you're busy with"); completed tasks are not shown —
  the lens is about current occupation.
  """

  import Ecto.Query

  alias Sponte.Accounts.{Scope, User}
  alias Sponte.Board
  alias Sponte.Board.Visibility
  alias Sponte.Circles.{CircleProjection, MembershipProjection}
  alias Sponte.Journal.{ParticipationProjection, TaskProjection}
  alias Sponte.Repo

  @doc """
  The lens over one circle, or `nil` unless the scope's user holds it —
  the lens exists for the holder alone; a member's symmetric knowledge
  of it comes from the membership itself (022), not from seeing it.

  Returns `%{members: [%{user_id, entries}]}` — every current member,
  including those with no entries (the empty row is neutral wording at
  the UI boundary, not an omission). Member order is left to the
  caller (neutral, by display name — names live at the UI boundary).
  Entries, freshest activity first:

    * `%{kind: :task, task, picture}` — the holder is involved
      (`Sponte.Board.Visibility`): the ordinary row, title and all;
    * `%{kind: :anonymous, state, last_activity_at}` — the holder is
      not: temperature and activity age only. `:waiting` is the bare
      fact — the wait texts never reach this structure, and neither
      does the task id.

  No aggregates, no cross-member sorting, no comparisons — the ban on
  performance tables (concept-v4) is taken literally; the per-member
  entry count is the only number the caller may show.
  """
  def for_holder(%Scope{} = scope, circle_id, now \\ DateTime.utc_now()) do
    case with_entry_refs(scope, circle_id, now) do
      nil ->
        nil

      {lens, _refs} ->
        %{
          lens
          | members:
              Enum.map(lens.members, fn member ->
                %{member | entries: Enum.map(member.entries, &Map.delete(&1, :ref))}
              end)
        }
    end
  end

  @doc """
  `for_holder/3` plus opaque action references for the reasoned-entry
  UI (task 024): `{lens, %{ref => task_id}}`, or `nil` for a
  non-holder. Each anonymous entry carries a `ref` — a random token,
  generated fresh per entry and per read, so the DOM can name an
  action target without ever naming the task: two members inside one
  hidden task get two unrelated refs, and yesterday's ref matches
  nothing today. The task id side of the pair stays on the server.
  """
  def with_entry_refs(
        %Scope{user: %User{id: user_id}} = scope,
        circle_id,
        now \\ DateTime.utc_now()
      ) do
    case Repo.get(CircleProjection, circle_id) do
      %CircleProjection{holder_id: ^user_id} ->
        member_ids = member_ids(circle_id)
        occupations = occupations(member_ids)
        task_ids = occupations |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
        visible_ids = visible_ids(scope, task_ids)

        tasks =
          from(t in TaskProjection, where: t.task_id in ^MapSet.to_list(visible_ids))
          |> Repo.all()
          |> Map.new(&{&1.task_id, &1})

        pictures = Board.pictures(scope, MapSet.to_list(visible_ids), now)

        temperatures =
          task_ids |> Enum.reject(&MapSet.member?(visible_ids, &1)) |> Board.temperatures(now)

        by_member = Enum.group_by(occupations, &elem(&1, 0), &elem(&1, 1))

        ctx = %{
          visible_ids: visible_ids,
          tasks: tasks,
          pictures: pictures,
          temperatures: temperatures
        }

        {members, refs} =
          Enum.map_reduce(member_ids, %{}, &member_entries(&1, &2, by_member, ctx))

        {%{members: members}, refs}

      _ ->
        nil
    end
  end

  # One member's lens row; `refs` threads the anonymous ref -> task_id
  # map through all members.
  defp member_entries(member_id, refs, by_member, ctx) do
    {entries, refs} =
      by_member
      |> Map.get(member_id, [])
      |> Enum.map_reduce(refs, &lens_entry(&1, &2, ctx))

    entries =
      Enum.sort_by(entries, &(-DateTime.to_unix(entry_activity(&1), :microsecond)))

    {%{user_id: member_id, entries: entries}, refs}
  end

  # A visible task is shown as itself; an invisible one only as its
  # temperature behind a one-off ref.
  defp lens_entry(task_id, refs, ctx) do
    if MapSet.member?(ctx.visible_ids, task_id) do
      {%{kind: :task, task: ctx.tasks[task_id], picture: ctx.pictures[task_id]}, refs}
    else
      temperature = ctx.temperatures[task_id]
      ref = Ecto.UUID.generate()

      {%{
         kind: :anonymous,
         ref: ref,
         state: temperature.state,
         last_activity_at: temperature.last_activity_at
       }, Map.put(refs, ref, task_id)}
    end
  end

  defp entry_activity(%{kind: :task, picture: picture}), do: picture.last_activity_at
  defp entry_activity(%{kind: :anonymous, last_activity_at: at}), do: at

  defp member_ids(circle_id) do
    from(m in MembershipProjection,
      where: m.circle_id == ^circle_id and m.state == "member",
      select: m.user_id
    )
    |> Repo.all()
  end

  # A member's current occupation: active participations in open,
  # non-archived tasks — `{user_id, task_id}` pairs.
  defp occupations([]), do: []

  defp occupations(member_ids) do
    from(p in ParticipationProjection,
      join: t in TaskProjection,
      on: t.task_id == p.task_id,
      where:
        p.user_id in ^member_ids and p.role == "active" and is_nil(p.left_at) and
          t.open and is_nil(t.archived_at),
      select: {p.user_id, p.task_id}
    )
    |> Repo.all()
  end

  defp visible_ids(_scope, []), do: MapSet.new()

  defp visible_ids(scope, task_ids) do
    from(t in TaskProjection,
      where:
        t.task_id in ^task_ids and
          t.task_id in subquery(Visibility.visible_task_ids(scope)),
      select: t.task_id
    )
    |> Repo.all()
    |> MapSet.new()
  end
end
