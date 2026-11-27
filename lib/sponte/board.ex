defmodule Sponte.Board do
  @moduledoc """
  The reading layer: the personal board and the task picture.

  Everything here is a computation over projections — task states are
  never stored (docs/concept-v4.md, "Состояния задачи"). No
  human-facing strings leave this module: atoms and structures only,
  the product vocabulary lives at the UI boundary.

  Task state, in priority order `:completed` > `:waiting` >
  `:cold`/`:cooling` > `:moving`:

    * `:completed` — the task is closed;
    * `:waiting` — there are active participants and *all* of them
      wait: a known state with visible reasons, not a problem;
    * `:cooling` / `:cold` — no events for 5 / 10 calendar days and no
      declared waits: a signal the picture may be stale, not a verdict
      on the work;
    * `:moving` — otherwise. This includes the edge where activity is
      older than the threshold but only *part* of the actives wait
      (decided 2026-08-12: by the letter of the concept, any declared
      wait rules cooling out; real use may revisit this).

  Archived tasks are excluded from every computation and every zone.

  Visibility is this layer's responsibility: every viewer-facing read
  takes the viewer's `%Scope{}` as its first argument — the single
  reading gate, symmetric to `Sponte.Journal.append/5` on the writing
  side — and applies `Sponte.Board.Visibility`: a person sees a task
  iff the journal holds a fact of their involvement (contract:
  docs/visibility.md). An invisible task is indistinguishable from a
  missing one; a link across the boundary is a fact without a title
  (`task_titles/2` returns no entry, so the other side renders
  untitled). The one deliberate exception is `invite_candidates/2` —
  see its doc.

  `now` is a parameter (defaulting to `DateTime.utc_now/0`) wherever an
  age is computed, so threshold tests need no clock manipulation. Days
  are calendar days, not 24-hour spans. `now` carries the viewer's zone
  (task 040): ages shown to a person — of a wait, an estimate, an
  invitation — are counted in that zone. The cooling thresholds are
  shared by everyone and stay on UTC dates whatever zone `now` is in
  (task 040 §3.1).
  """

  import Ecto.Query

  alias Sponte.Accounts.{Scope, User}
  alias Sponte.Board.Visibility
  alias Sponte.Journal

  alias Sponte.Journal.{
    AttachmentProjection,
    Event,
    InvitationProjection,
    LinkProjection,
    ParticipationProjection,
    TaskProjection
  }

  alias Sponte.Repo

  @cooling_after_days 5
  @cold_after_days 10

  @doc """
  The picture of one task, or `nil` if the task is missing or archived.

  Returns `%{state, active_working, active_waiting, observers,
  last_activity_at, waits}` where `waits` is a list of
  `%{user_id, on, description, since}`. Counters: working — actives
  without a wait, waiting — actives with one, observers — current
  observers. The UI renders "2 работают, 1 ждёт · активность вчера"
  from this structure in the viewer's language; no strings here.
  An invisible task yields `nil`, exactly like a missing one.
  """
  def picture(%Scope{} = scope, task_id, now \\ DateTime.utc_now()) do
    pictures(scope, [task_id], now) |> Map.get(task_id)
  end

  @doc """
  Pictures for a batch of tasks: `%{task_id => picture}`. Two queries
  for the whole batch — the board calls this, never `picture/3` per
  task. Archived and invisible tasks are silently absent from the
  result.
  """
  def pictures(%Scope{} = scope, task_ids, now \\ DateTime.utc_now())
      when is_list(task_ids) do
    from(t in TaskProjection,
      where:
        t.task_id in ^task_ids and is_nil(t.archived_at) and
          t.task_id in subquery(Visibility.visible_task_ids(scope))
    )
    |> Repo.all()
    |> build_pictures(now)
  end

  @doc """
  Temperatures for the lens (task 023) — the one deliberately
  scope-free read whose output reaches a person's eyes:
  `%{task_id => %{state, last_activity_at}}` for the given non-archived
  tasks, and nothing else. The lens shows a circle holder the state of
  a member's task without involvement, on the strength of the member's
  consent (docs/org-lens.md); the return shape enforces the anonymity —
  no titles, no names, no wait texts can pass through it. Thresholds
  stay in one place: this is `pictures/3` minus the scope filter and
  minus everything textual. Called by `Sponte.Circles.Lens` only.
  """
  def temperatures(task_ids, now \\ DateTime.utc_now()) when is_list(task_ids) do
    from(t in TaskProjection, where: t.task_id in ^task_ids and is_nil(t.archived_at))
    |> Repo.all()
    |> build_pictures(now)
    |> Map.new(fn {task_id, picture} ->
      {task_id, %{state: picture.state, last_activity_at: picture.last_activity_at}}
    end)
  end

  @doc """
  The team view (task 010): every non-archived task the viewer sees,
  with its picture, grouped by computed state — a pure projection over
  the journal. The viewer's personal subgraph (docs/visibility.md):
  nobody holds a view of everything, managers included.

  Returns an ordered list of `{state, entries}` (entries are
  `%{task, picture}`); empty groups are absent. Unlike the personal
  board, `:cooling` and `:cold` are separate groups. Order and
  in-group sorting are product defaults that real use will revisit:
  stalled by the oldest wait first, cooling/cold stalest first,
  moving freshest first, completed by activity freshness (the last
  event of a completed task is normally its completion). A constant
  number of queries regardless of task count.
  """
  def overview(%Scope{} = scope, now \\ DateTime.utc_now()) do
    tasks =
      from(t in TaskProjection,
        where: is_nil(t.archived_at) and t.task_id in subquery(Visibility.visible_task_ids(scope))
      )
      |> Repo.all()

    pics = build_pictures(tasks, now)

    grouped =
      tasks
      |> Enum.map(&%{task: &1, picture: Map.fetch!(pics, &1.task_id)})
      |> Enum.group_by(& &1.picture.state)

    for state <- [:waiting, :cooling, :cold, :moving, :completed],
        entries = Map.get(grouped, state, []),
        entries != [] do
      {state, sort_overview_group(state, entries)}
    end
  end

  # A :waiting picture always carries waits (that is what the state
  # means), sorted oldest-first by build_picture/3.
  defp sort_overview_group(:waiting, entries) do
    Enum.sort_by(entries, &DateTime.to_unix(hd(&1.picture.waits).since, :microsecond))
  end

  defp sort_overview_group(state, entries) when state in [:cooling, :cold] do
    Enum.sort_by(entries, &DateTime.to_unix(&1.task.last_activity_at, :microsecond))
  end

  defp sort_overview_group(_state, entries) do
    Enum.sort_by(entries, &(-DateTime.to_unix(&1.task.last_activity_at, :microsecond)))
  end

  @doc """
  Links between non-archived tasks, for the team view's graph
  (task 011): `%{needed_by, depends_on, kind}` with `kind` as
  `:hard` / `:soft`. A link touching an archived task is not shown.
  Stable order, so the graph layout is deterministic.

  At least one end must be visible to the viewer; a link whose other
  end is invisible is still returned — the connection is a fact the
  graph shows without a title (docs/visibility.md). A link between two
  invisible tasks does not exist for the viewer.
  """
  def overview_links(%Scope{} = scope) do
    live_tasks = from(t in TaskProjection, where: is_nil(t.archived_at), select: t.task_id)

    from(l in LinkProjection,
      where:
        l.needed_by_task_id in subquery(live_tasks) and
          l.depends_on_task_id in subquery(live_tasks) and
          (l.needed_by_task_id in subquery(Visibility.visible_task_ids(scope)) or
             l.depends_on_task_id in subquery(Visibility.visible_task_ids(scope))),
      order_by: [l.needed_by_task_id, l.depends_on_task_id]
    )
    |> Repo.all()
    |> Enum.map(
      &%{
        needed_by: &1.needed_by_task_id,
        depends_on: &1.depends_on_task_id,
        kind: String.to_existing_atom(&1.kind)
      }
    )
  end

  @doc """
  Tasks a given task can be linked with (task 015): every non-archived
  task except itself and those already linked to it — linking either
  again is noise. Only tasks the viewer sees: one cannot point at a
  task one does not know exists. Ordered by title for a stable form.
  """
  def link_candidates(%Scope{} = scope, task_id) do
    already_linked =
      from(l in LinkProjection,
        where: l.needed_by_task_id == ^task_id or l.depends_on_task_id == ^task_id,
        select: {l.needed_by_task_id, l.depends_on_task_id}
      )
      |> Repo.all()
      |> Enum.flat_map(fn {a, b} -> [a, b] end)

    from(t in TaskProjection,
      where:
        is_nil(t.archived_at) and t.task_id != ^task_id and
          t.task_id not in ^already_linked and
          t.task_id in subquery(Visibility.visible_task_ids(scope)),
      order_by: t.title
    )
    |> Repo.all()
  end

  @doc """
  The personal board — all four zones in one call, a constant number
  of queries regardless of board size:

    * `doing` — my active participations, each entry
      `%{task, picture, waited_on_by_me?, waiting_on_me}`;
      `waiting_on_me` lists user ids whose wait with `on: "person"`
      points at me — a highlight, not an obligation. Completed tasks
      stay while I am still active in them (decision #2: I must see
      the completion to exit or reopen). Marked tasks first, then by
      activity freshness;
    * `waiting` — my declared waits: `%{task, waiting_on, since,
      age_days}`, longest wait first;
    * `invited` — my pending invitations: `%{task, invitation_id,
      invited_by, requester_id, context, invited_at, age_days}`,
      oldest first; `requester_id` is the author of `task_created`;
    * `observing` — observed tasks with their pictures:
      `%{task, picture}`, freshest activity first. Completed tasks
      stay (the requester must see completion on the board);
      archived ones do not.

  Every zone derives from the viewer's own participations and
  invitations, so the board is scoped by construction — visibility
  needs no extra filter here.
  """
  def for_user(%Scope{user: %User{id: user_id}}, now \\ DateTime.utc_now()) do
    rows =
      from(p in ParticipationProjection,
        join: t in TaskProjection,
        on: t.task_id == p.task_id,
        where: p.user_id == ^user_id and is_nil(p.left_at) and is_nil(t.archived_at),
        select: {p, t}
      )
      |> Repo.all()

    # Completed tasks stay in `doing` while I am still active in them:
    # decision #2 — remaining active participants must see the completion
    # on their board to exit on their own or reopen. Only leaving (or
    # archiving) removes the task from the zone.
    doing_rows = for {p, t} <- rows, p.role == "active", do: {p, t}
    observed_tasks = for {p, t} <- rows, p.role == "observer", do: t

    # One picture batch for both zones that show pictures.
    pics =
      (Enum.map(doing_rows, fn {_p, t} -> t end) ++ observed_tasks)
      |> Enum.uniq_by(& &1.task_id)
      |> build_pictures(now)

    %{
      doing: doing_zone(doing_rows, user_id, pics),
      waiting: waiting_zone(doing_rows, now),
      invited: invited_zone(user_id, now),
      observing: observing_zone(observed_tasks, pics)
    }
  end

  @doc """
  Everything the task page shows, or `nil` if the task is missing,
  archived — or invisible to the viewer: an invisible task is
  indistinguishable from a missing one (docs/visibility.md). Returns
  `%{task, picture, participants, circle, links, files, horizon}`.
  `files` are the task's current attachments
  (`%AttachmentProjection{}`, oldest first); removed and redacted ones
  live only in the history.
  Participants are the current ones (actives first, then observers, by
  join time), each `%{user_id, role, waiting_on, waiting_since,
  wait_age_days, estimate_date, estimate_since, estimate_age_days}`.
  Links are `%{other_task_id, other_title, kind, direction}` where
  direction is relative to this task: `:needs_other` (this task needs
  the other one) or `:needed_by_other`; `other_title` is `nil` when
  the other end is invisible to the viewer — the link is a fact
  without a title.

  `circle` is the rest of the circle of visibility — the page must
  show everyone who sees the task, or "narrow the circle → new task"
  cannot be reasoned about: `former` (`%{user_id, left_at}`, people
  who left, by leave time) and `invited` (`%{invitee_id, state,
  invited_at}`, invitations in the pending / declined / redirected
  fate whose invitee never joined, by invite time). Accepted invitees
  and returned former participants appear under `participants`
  instead.

  `horizon` is the derived forecast of task 017 — never stored, never
  declared: the maximum of the active participants' own estimates plus
  the honest count of actives without one, or `nil` when no active
  holds an estimate. Deliberately absent from `picture`: the horizon
  shows on the task page only (docs/estimates.md, deferred fork).
  """
  def task_view(%Scope{} = scope, task_id, now \\ DateTime.utc_now()) do
    with true <- Visibility.visible?(scope, task_id),
         %TaskProjection{archived_at: nil} = task <- Repo.get(TaskProjection, task_id) do
      parts = current_participations([task_id]) |> Map.get(task_id, [])

      %{
        task: task,
        picture: build_picture(task, parts, now),
        circle: circle_of(task_id),
        links: links_of(scope, task_id),
        files: files_of(task_id),
        horizon: horizon(parts),
        participants:
          parts
          |> Enum.sort_by(fn p ->
            {if(p.role == "active", do: 0, else: 1), DateTime.to_unix(p.joined_at, :microsecond)}
          end)
          |> Enum.map(fn p ->
            %{
              user_id: p.user_id,
              role: p.role,
              waiting_on: p.waiting_on,
              waiting_since: p.waiting_since,
              wait_age_days: p.waiting_since && age_days(p.waiting_since, now),
              estimate_date: p.estimate_date,
              estimate_since: p.estimate_since,
              estimate_age_days: p.estimate_since && age_days(p.estimate_since, now)
            }
          end)
      }
    else
      _ -> nil
    end
  end

  defp files_of(task_id) do
    from(a in AttachmentProjection,
      where: a.task_id == ^task_id and is_nil(a.removed_at),
      order_by: a.attached_at
    )
    |> Repo.all()
  end

  # The rest of the circle of visibility: former participants and
  # invitations whose invitee never joined. Wait-mentioned outsiders
  # are possible through the API but not through the UI (a wait names
  # people already in the task), so the circle does not query events.
  defp circle_of(task_id) do
    participations =
      from(p in ParticipationProjection, where: p.task_id == ^task_id) |> Repo.all()

    ever_joined = MapSet.new(participations, & &1.user_id)

    invited =
      from(i in InvitationProjection,
        where: i.task_id == ^task_id and i.state != "accepted",
        order_by: i.invited_at
      )
      |> Repo.all()
      |> Enum.reject(&MapSet.member?(ever_joined, &1.invitee_id))
      |> Enum.map(&%{invitee_id: &1.invitee_id, state: &1.state, invited_at: &1.invited_at})

    former =
      participations
      |> Enum.filter(& &1.left_at)
      |> Enum.sort_by(&DateTime.to_unix(&1.left_at, :microsecond))
      |> Enum.map(&%{user_id: &1.user_id, left_at: &1.left_at})

    %{former: former, invited: invited}
  end

  defp horizon(participations) do
    {with_estimate, without} =
      participations
      |> Enum.filter(&(&1.role == "active"))
      |> Enum.split_with(& &1.estimate_date)

    case with_estimate do
      [] ->
        nil

      _some ->
        %{
          date: with_estimate |> Enum.map(& &1.estimate_date) |> Enum.max(Date),
          with_estimate: length(with_estimate),
          without_estimate: length(without)
        }
    end
  end

  @doc """
  The full history of one task in version order — what the task page
  renders under "What happened". A viewer read: the system-side twin
  is `Sponte.Journal.task_events/1` (projector concerns, notification
  routing), which stays scope-free by design.

  An invisible task has no history for the viewer — `[]`, the same
  answer a missing task gives. A visible one yields the full history:
  involvement opens the task with all its past (the product's promise
  of full context to whoever steps in).
  """
  def task_history(%Scope{} = scope, task_id) do
    if Visibility.visible?(scope, task_id) do
      Journal.task_events(task_id)
    else
      []
    end
  end

  @doc """
  One attachment for downloading, or `nil`. The download inherits the
  task's visibility (docs/attachments.md): a missing, removed,
  redacted or invisible file — and a file of an archived task — all
  give the same `nil`, so the controller answers identically for every
  one of them.
  """
  def attachment(%Scope{} = scope, task_id, attachment_id) do
    with true <- Visibility.visible?(scope, task_id),
         %TaskProjection{archived_at: nil} <- Repo.get(TaskProjection, task_id),
         %AttachmentProjection{task_id: ^task_id, removed_at: nil} = attachment <-
           Repo.get(AttachmentProjection, attachment_id) do
      attachment
    else
      _ -> nil
    end
  end

  @doc """
  Titles for a batch of tasks: `%{task_id => title}` — one query, so
  the web layer can name linked tasks in the history without touching
  Repo. Archived tasks are included: an old link may point at one and
  its row in the history still needs a name. Invisible tasks are
  absent — a link to one is a fact without a title, and the callers
  render the missing entry as exactly that.
  """
  def task_titles(%Scope{} = scope, task_ids) when is_list(task_ids) do
    fetch_titles(scope, task_ids)
  end

  defp fetch_titles(_scope, []), do: %{}

  defp fetch_titles(scope, task_ids) do
    from(t in TaskProjection,
      where: t.task_id in ^task_ids and t.task_id in subquery(Visibility.visible_task_ids(scope)),
      select: {t.task_id, t.title}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  People who can be invited into the task: everyone except the current
  participants and those with a pending invitation — inviting either
  again is noise. Former participants are eligible: they may be called
  back. Ordered by email for a stable list.

  Deliberately **not** filtered by visibility (docs/visibility.md):
  the candidates are people, not tasks, and inviting is the standard
  mechanism for widening the circle — anyone in the task may call in
  anyone on the instance. The invitation itself is what makes the task
  visible to the invitee.
  """
  def invite_candidates(%Scope{} = _scope, task_id) do
    current =
      from(p in ParticipationProjection,
        where: p.task_id == ^task_id and is_nil(p.left_at),
        select: p.user_id
      )

    pending =
      from(i in InvitationProjection,
        where: i.task_id == ^task_id and i.state == "pending",
        select: i.invitee_id
      )

    from(u in User,
      where: u.id not in subquery(current) and u.id not in subquery(pending),
      order_by: u.email
    )
    |> Repo.all()
  end

  # -- Zones -----------------------------------------------------------------

  defp doing_zone(doing_rows, user_id, pics) do
    waiters =
      waiting_on_me_by_task(user_id, Enum.map(doing_rows, fn {_p, t} -> t.task_id end))

    doing_rows
    |> Enum.map(fn {_p, t} ->
      waiting_on_me = Map.get(waiters, t.task_id, [])

      %{
        task: t,
        picture: Map.fetch!(pics, t.task_id),
        waited_on_by_me?: waiting_on_me != [],
        waiting_on_me: waiting_on_me
      }
    end)
    |> Enum.sort_by(fn e ->
      {if(e.waited_on_by_me?, do: 0, else: 1),
       -DateTime.to_unix(e.task.last_activity_at, :microsecond)}
    end)
  end

  # Waits in completed tasks are noise and are not shown.
  defp waiting_zone(doing_rows, now) do
    for {p, t} <- doing_rows, p.waiting_on && t.open do
      %{
        task: t,
        waiting_on: p.waiting_on,
        since: p.waiting_since,
        age_days: age_days(p.waiting_since, now)
      }
    end
    |> Enum.sort_by(&DateTime.to_unix(&1.since, :microsecond))
  end

  defp invited_zone(user_id, now) do
    from(i in InvitationProjection,
      join: t in TaskProjection,
      on: t.task_id == i.task_id,
      where: i.invitee_id == ^user_id and i.state == "pending" and is_nil(t.archived_at),
      select: {i, t}
    )
    |> Repo.all()
    |> then(fn rows ->
      requesters = requesters_by_task(Enum.map(rows, fn {i, _t} -> i.task_id end))

      Enum.map(rows, fn {i, t} ->
        %{
          task: t,
          invitation_id: i.invitation_id,
          invited_by: i.invited_by,
          requester_id: Map.get(requesters, i.task_id),
          context: i.context,
          invited_at: i.invited_at,
          age_days: age_days(i.invited_at, now)
        }
      end)
    end)
    |> Enum.sort_by(&DateTime.to_unix(&1.invited_at, :microsecond))
  end

  defp observing_zone(tasks, pics) do
    tasks
    |> Enum.map(fn t -> %{task: t, picture: Map.fetch!(pics, t.task_id)} end)
    |> Enum.sort_by(&(-DateTime.to_unix(&1.task.last_activity_at, :microsecond)))
  end

  # The requester is the author of `task_created` (auto-observer since
  # the command layer joins them in the same append).
  defp requesters_by_task([]), do: %{}

  defp requesters_by_task(task_ids) do
    from(e in Event,
      where: e.task_id in ^task_ids and e.type == "task_created",
      select: {e.task_id, e.actor_id}
    )
    |> Repo.all()
    |> Map.new()
  end

  # Someone else's wait "on a person, ref = me" among the current
  # participants of my "doing" tasks. One query for the whole board;
  # returns `%{task_id => [user_id]}` ordered by wait age (oldest first).
  defp waiting_on_me_by_task(_user_id, []), do: %{}

  defp waiting_on_me_by_task(user_id, task_ids) do
    from(p in ParticipationProjection,
      where: p.task_id in ^task_ids and is_nil(p.left_at) and not is_nil(p.waiting_on)
    )
    |> Repo.all()
    |> Enum.filter(fn p ->
      p.waiting_on["on"] == "person" and p.waiting_on["ref"] == user_id
    end)
    |> Enum.sort_by(&DateTime.to_unix(&1.waiting_since, :microsecond))
    |> Enum.group_by(& &1.task_id, & &1.user_id)
  end

  # -- Links -----------------------------------------------------------------

  # Both directions in one query, titles in another. Links to archived
  # tasks stay visible: the connection is a fact, not a state.
  defp links_of(%Scope{} = scope, task_id) do
    links =
      from(l in LinkProjection,
        where: l.needed_by_task_id == ^task_id or l.depends_on_task_id == ^task_id
      )
      |> Repo.all()
      |> Enum.map(fn l ->
        if l.needed_by_task_id == task_id do
          %{other_task_id: l.depends_on_task_id, kind: l.kind, direction: :needs_other}
        else
          %{other_task_id: l.needed_by_task_id, kind: l.kind, direction: :needed_by_other}
        end
      end)

    titles = task_titles(scope, Enum.map(links, & &1.other_task_id))

    links
    |> Enum.map(&Map.put(&1, :other_title, Map.get(titles, &1.other_task_id)))
    |> Enum.sort_by(&{&1.kind, &1.other_title})
  end

  # -- Picture ---------------------------------------------------------------

  defp build_pictures(tasks, now) do
    parts = current_participations(Enum.map(tasks, & &1.task_id))

    Map.new(tasks, fn t ->
      {t.task_id, build_picture(t, Map.get(parts, t.task_id, []), now)}
    end)
  end

  defp current_participations([]), do: %{}

  defp current_participations(task_ids) do
    from(p in ParticipationProjection,
      where: p.task_id in ^task_ids and is_nil(p.left_at)
    )
    |> Repo.all()
    |> Enum.group_by(& &1.task_id)
  end

  defp build_picture(task, participations, now) do
    {actives, observers} = Enum.split_with(participations, &(&1.role == "active"))
    {waiting, working} = Enum.split_with(actives, & &1.waiting_on)

    %{
      state: compute_state(task, actives, now),
      active_working: length(working),
      active_waiting: length(waiting),
      observers: length(observers),
      last_activity_at: task.last_activity_at,
      waits:
        waiting
        |> Enum.map(fn p ->
          %{
            user_id: p.user_id,
            on: p.waiting_on["on"],
            description: p.waiting_on["description"],
            since: p.waiting_since
          }
        end)
        |> Enum.sort_by(&DateTime.to_unix(&1.since, :microsecond))
    }
  end

  defp compute_state(%TaskProjection{open: false}, _actives, _now), do: :completed

  defp compute_state(task, actives, now) do
    waits = Enum.count(actives, & &1.waiting_on)
    # Thresholds are one picture for everyone: UTC dates (task 040 §3.1).
    idle_days = age_days(task.last_activity_at, DateTime.shift_zone!(now, "Etc/UTC"))

    cond do
      actives != [] and waits == length(actives) -> :waiting
      waits == 0 and idle_days >= @cold_after_days -> :cold
      waits == 0 and idle_days >= @cooling_after_days -> :cooling
      true -> :moving
    end
  end

  defp age_days(datetime, now), do: Sponte.TimeZone.calendar_days(datetime, now)
end
