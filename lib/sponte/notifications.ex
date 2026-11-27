defmodule Sponte.Notifications do
  @moduledoc """
  Notifications — the first real consumer of the journal's public
  contract. It reads `Sponte.Journal.events_after/2` from its own
  persistent cursor (`Sponte.Notifications.Cursor`), so delivery
  survives restarts and a rerun over the same events sends nothing:
  idempotency lives on the consumer's side, as the contract demands.
  Neither `Sponte.Coordination` nor the web layer know this module
  exists.

  The policy is one line and has no settings: **immediate — only what
  demands the recipient's action** (an invitation — into a task or
  into a circle; someone declared a wait on me; a task I was active in
  got reopened); **everything else — the daily digest** over watched
  tasks and held circles. Settings appear when real use shows where
  the single policy errs — not earlier.

  Circle events live in their own journal whose ids carry no cursor
  contract (`Sponte.Circles.Journal`), so the circle deliveries never
  read an id cursor: immediate invitations come from the pending rows
  of the membership projection (idempotent through the delivery log),
  the digest from a `recorded_at` window — the same window the task
  digest uses.

  An email never goes to the author of the event.
  """

  import Ecto.Query

  alias Sponte.{Accounts, Board, Journal, Mailer}
  alias Sponte.Accounts.Scope
  alias Sponte.Circles
  alias Sponte.Circles.{CircleProjection, MembershipProjection}
  alias Sponte.Journal.{Event, ParticipationProjection}
  alias Sponte.Notifications.{Cursor, Delivery, Email}
  alias Sponte.Repo

  @consumer "notifications"
  @batch 200

  @doc "The journal consumer's cursor name — shared with `Sponte.Release`."
  def consumer, do: @consumer

  # -- Immediate -------------------------------------------------------------

  @doc """
  Reads the task journal from the saved cursor, sends the immediate
  emails, advances the cursor — then delivers the pending circle
  invitations. Returns the number of task events processed plus circle
  invitations sent; a second run over the same state processes zero
  and sends nothing.
  """
  def deliver_immediate do
    deliver_batch(Cursor.get(@consumer), 0) + deliver_circle_invitations()
  end

  defp deliver_batch(cursor, done) do
    case Journal.events_after(cursor, @batch) do
      [] ->
        done

      events ->
        Enum.each(events, &handle_event/1)
        last = List.last(events).event_id
        Cursor.put(@consumer, last)

        case length(events) do
          @batch -> deliver_batch(last, done + @batch)
          n -> done + n
        end
    end
  end

  # An invitation demands an answer — it goes to the invitee at once.
  defp handle_event(%Event{type: "invited"} = e) do
    send_to(e.payload["invitee_id"], e, fn recipient, actor, title ->
      Email.invitation(recipient, actor, title, e.payload["context"])
    end)
  end

  # A wait declared on a person demands that person's action.
  defp handle_event(%Event{type: "waiting", payload: %{"on" => "person"}} = e) do
    send_to(e.payload["ref"], e, fn recipient, actor, title ->
      Email.waiting(recipient, e, actor, title)
    end)
  end

  # A reopening calls back the people who did the work: everyone who
  # was ever active in the task, per its own journal. Observers hear
  # about it in the digest instead.
  defp handle_event(%Event{type: "reopened"} = e) do
    for user_id <- ever_active_user_ids(e.task_id) do
      send_to(user_id, e, fn recipient, actor, title ->
        Email.reopened(recipient, e, actor, title)
      end)
    end

    :ok
  end

  defp handle_event(%Event{}), do: :ok

  # Delivers one built email — never to the event's author; a recipient
  # that does not resolve to a user is silently skipped. The delivery
  # log guards the Oban retry path: a job that failed mid-batch restarts
  # from the batch's first event, and already-sent emails must not go
  # out a second time. Board reads run under the recipient's scope:
  # delivery shows a person only what that person may see.
  defp send_to(user_id, %Event{} = e, build) do
    key = "#{e.event_id}:#{user_id}"

    with true <- is_binary(user_id) and user_id != e.actor_id,
         false <- Delivery.sent?("immediate", key),
         users = Accounts.users_map([user_id, e.actor_id]),
         %{} = recipient <- users[user_id] do
      title = Board.task_titles(Scope.for_user(recipient), [e.task_id])[e.task_id]
      deliver_once("immediate", key, build.(recipient, users[e.actor_id], title))
    else
      _ -> :ok
    end
  end

  # Sends one email and records it in the delivery log. An address the
  # mailer refuses as unencodable (task 038) will never become sendable:
  # the mailer has logged a warning, and the email is recorded as handled
  # so that neither this run nor a later one tries it again — the batch
  # moves on instead of failing the job on every retry. Any other error
  # still fails the job: a transient SMTP failure deserves the retry.
  defp deliver_once(consumer, key, %Swoosh.Email{} = email) do
    case Mailer.deliver(email) do
      {:ok, _} -> Delivery.record(consumer, key)
      {:error, {:unencodable_address, _}} -> Delivery.record(consumer, key)
    end
  end

  # A circle invitation demands an answer — it goes to the invitee at
  # once. Driven by the projection, not an id cursor: a pending row
  # without a delivery record is exactly "not yet told". An invitation
  # answered before the minute cron fires sends nothing — telling a
  # person about a question they already answered is noise.
  defp deliver_circle_invitations do
    from(m in MembershipProjection,
      join: c in CircleProjection,
      on: c.circle_id == m.circle_id,
      where: m.state == "pending",
      order_by: m.invited_at,
      select: {m, c}
    )
    |> Repo.all()
    |> Enum.count(fn {m, c} -> send_circle_invitation(m, c) end)
  end

  defp send_circle_invitation(%MembershipProjection{} = m, %CircleProjection{} = circle) do
    with false <- Delivery.sent?("circle_invitation", m.invitation_id),
         users = Accounts.users_map([m.user_id, circle.holder_id]),
         %{} = recipient <- users[m.user_id] do
      deliver_once(
        "circle_invitation",
        m.invitation_id,
        Email.circle_invitation(recipient, users[circle.holder_id], circle)
      )

      true
    else
      _ -> false
    end
  end

  # Ever-active means the task's journal says so: joined as active, or
  # had their role changed to active.
  defp ever_active_user_ids(task_id) do
    task_id
    |> Journal.task_events()
    |> Enum.filter(fn e ->
      (e.type == "participation_joined" and e.payload["role"] == "active") or
        (e.type == "role_changed" and e.payload["to"] == "active")
    end)
    |> Enum.map(& &1.actor_id)
    |> Enum.uniq()
  end

  # -- Daily digest ----------------------------------------------------------

  @doc """
  One email per person about the tasks they currently watch — what
  moved in the last day (grouped by task, phrased by the product
  vocabulary) and what just went quiet — plus, for a circle holder,
  the answers in their circles: who entered, declined or left.
  Nothing to say — no email at all. `now` is a parameter so threshold
  tests need no clock.
  """
  def deliver_digest(now \\ Sponte.TimeZone.now(Sponte.TimeZone.instance())) do
    for user <- digest_recipients() do
      # One digest per person per day, even across Oban retries: a
      # failure mid-loop must not resend the digests delivered before it.
      # The day is the instance's (task 040) — the cron's own calendar.
      key = "#{DateTime.to_date(now)}:#{user.id}"

      with false <- Delivery.sent?("digest", key),
           %Swoosh.Email{} = email <- build_digest(user, now) do
        deliver_once("digest", key, email)
      else
        _ -> :ok
      end
    end

    :ok
  end

  # Watchers of tasks plus holders of circles — either kind of news
  # makes a person a digest candidate; whether there is anything to
  # say is decided per person in build_digest/2.
  defp digest_recipients do
    observer_ids =
      from(p in ParticipationProjection,
        where: p.role == "observer" and is_nil(p.left_at),
        select: p.user_id,
        distinct: true
      )
      |> Repo.all()

    holder_ids =
      from(c in CircleProjection, select: c.holder_id, distinct: true) |> Repo.all()

    (observer_ids ++ holder_ids)
    |> Accounts.users_map()
    |> Map.values()
  end

  defp build_digest(user, now) do
    scope = Scope.for_user(user)
    {moved, quiet} = watched_news(scope, user, now)
    circles = circle_news(user, now)

    if moved == [] and quiet == [] and circles == [] do
      nil
    else
      Email.digest(user, moved, quiet, circles, digest_ctx(scope, moved, circles, user, now))
    end
  end

  defp watched_news(scope, user, now) do
    case Board.for_user(scope, now).observing do
      [] ->
        {[], []}

      entries ->
        task_ids = Enum.map(entries, & &1.task.task_id)

        # The recipient's own events are not news to them.
        by_task =
          task_ids
          |> Journal.events_recorded_after(DateTime.add(now, -1, :day))
          |> Enum.reject(&(&1.actor_id == user.id))
          |> Enum.group_by(& &1.task_id)

        moved =
          entries
          |> Enum.filter(&Map.has_key?(by_task, &1.task.task_id))
          |> Enum.map(&Map.put(&1, :events, by_task[&1.task.task_id]))

        {moved, newly_quiet(scope, entries, by_task, now)}
    end
  end

  # Answers in the circles the person holds, over the same one-day
  # `recorded_at` window as the task digest: entered / declined / left,
  # grouped by circle. The holder is never the actor of these events,
  # but the author guard stays uniform.
  defp circle_news(user, now) do
    held_ids =
      from(c in CircleProjection, where: c.holder_id == ^user.id, select: c.circle_id)
      |> Repo.all()

    news =
      held_ids
      |> circle_events_since(DateTime.add(now, -1, :day))
      |> Enum.filter(
        &(&1.type in ~w(circle_invitation_accepted circle_invitation_declined circle_left))
      )
      |> Enum.reject(&(&1.actor_id == user.id))
      |> Enum.group_by(& &1.circle_id)

    from(c in CircleProjection, where: c.circle_id in ^Map.keys(news), order_by: c.name)
    |> Repo.all()
    |> Enum.map(&%{circle: &1, events: news[&1.circle_id]})
  end

  defp circle_events_since([], _since), do: []
  defp circle_events_since(ids, since), do: Circles.Journal.events_recorded_after(ids, since)

  # Tasks that crossed the cooling threshold within the last day: cool
  # now, and either were not cool yesterday or changed degree. States
  # come from Board — the thresholds are not duplicated here.
  defp newly_quiet(scope, entries, by_task, now) do
    candidates =
      Enum.filter(entries, fn %{task: t, picture: p} ->
        p.state in [:cooling, :cold] and not Map.has_key?(by_task, t.task_id)
      end)

    yesterday =
      candidates
      |> Enum.map(& &1.task.task_id)
      |> then(&Board.pictures(scope, &1, DateTime.add(now, -1, :day)))

    Enum.filter(candidates, fn %{task: t, picture: p} ->
      case yesterday[t.task_id] do
        nil -> true
        was -> was.state != p.state
      end
    end)
  end

  # Everything `Vocabulary.history_line/2` may need for the digest's
  # rows — same shape the task page builds. Circle rows only need the
  # actors' names, so those ids simply join the name batch.
  defp digest_ctx(scope, moved, circles, user, now) do
    events = Enum.flat_map(moved, & &1.events)

    name_ids =
      Enum.map(events, & &1.actor_id) ++
        Enum.flat_map(circles, fn %{events: circle_events} ->
          Enum.map(circle_events, & &1.actor_id)
        end) ++
        Enum.flat_map(events, fn e ->
          case e.type do
            "invited" -> [e.payload["invitee_id"]]
            "invite_redirected" -> [e.payload["to_user_id"]]
            _ -> []
          end
        end)

    titles =
      events
      |> Enum.filter(&(&1.type in ["linked", "unlinked"]))
      |> Enum.map(& &1.payload["other_task_id"])
      |> then(&Board.task_titles(scope, &1))

    # Grounds of reasoned entries (024): names only of circles the
    # recipient sees — the rest render as a fact without a name.
    entry_circles =
      events
      |> Enum.filter(&(&1.type == "circle_entry"))
      |> Enum.flat_map(&(&1.payload["circle_ids"] || []))
      |> then(&Circles.circle_names(scope, &1))

    redacted =
      for e <- events, e.type == "content_redacted", into: %{} do
        {e.payload["target_event_id"], e}
      end

    revised =
      for e <- events,
          e.type == "content_revised",
          not Map.has_key?(redacted, e.event_id),
          into: %{} do
        {e.payload["target_event_id"], e.payload["new_text"]}
      end

    attachments =
      for e <- events,
          e.type == "file_attached",
          not Map.has_key?(redacted, e.event_id),
          into: %{} do
        {e.payload["attachment_id"], e.payload["filename"]}
      end

    %{
      names: Accounts.users_map(Enum.reject(name_ids, &is_nil/1)),
      circles: entry_circles,
      titles: titles,
      attachments: attachments,
      revised: revised,
      redacted: redacted,
      viewer_id: user.id,
      now: now
    }
  end
end
