defmodule Sponte.Journal.Projector do
  @moduledoc """
  Applies an event to the projections. Called only from
  `Sponte.Journal.append/5`, inside the same transaction as the event
  write — projections cannot diverge from the journal.

  Semantic invariants (see docs/sponte-brief.md, "Семантика — не нарушать")
  are enforced here because only here a transactional view of the world
  exists: completion is forbidden while a hard dependency is open, and
  hard-link cycles are rejected. A violation calls `Repo.rollback/1` and
  the whole event transaction rolls back.
  """

  import Ecto.Query

  alias Sponte.Journal.{AttachmentProjection, Event, InvitationProjection, LinkProjection}
  alias Sponte.Journal.{ParticipationProjection, TaskProjection}
  alias Sponte.Repo

  def apply_event(%Event{type: "task_created"} = e) do
    Repo.insert!(%TaskProjection{
      task_id: e.task_id,
      title: e.payload["title"],
      description: e.payload["description"],
      open: true,
      last_activity_at: e.occurred_at
    })

    :ok
  end

  def apply_event(%Event{} = e) do
    bump_activity!(e)
    handle(e)
  end

  # -- Task ------------------------------------------------------------------

  defp handle(%Event{type: "title_changed"} = e) do
    update_task!(e.task_id, title: e.payload["title"])
  end

  defp handle(%Event{type: "description_changed"} = e) do
    update_task!(e.task_id, description: e.payload["description"])
  end

  defp handle(%Event{type: "completed"} = e) do
    # Decision #4: a hard link forbids exactly one thing — completing
    # the dependent task before the required one is completed.
    blocked? =
      from(l in LinkProjection,
        join: t in TaskProjection,
        on: t.task_id == l.depends_on_task_id,
        where: l.needed_by_task_id == ^e.task_id and l.kind == "hard" and t.open
      )
      |> Repo.exists?()

    if blocked?, do: Repo.rollback(:blocked_by_hard_link)

    # Decision #2: nothing happens to the remaining active participants.
    update_task!(e.task_id, open: false)
  end

  defp handle(%Event{type: "reopened"} = e) do
    # Decision #3: the reopener does not become an active participant —
    # participation is deliberately left untouched here.
    update_task!(e.task_id, open: true)
  end

  defp handle(%Event{type: "archived"} = e) do
    update_task!(e.task_id, archived_at: e.occurred_at)
  end

  # -- Participation ---------------------------------------------------------

  # circle_entry (024) is a join in projection terms: the holder's
  # reasoned entry creates ordinary observer participation — monotonic
  # involvement like any other; the reason and the grounds live in the
  # event, not in the projection.
  defp handle(%Event{type: type} = e) when type in ~w(participation_joined circle_entry) do
    Repo.insert!(
      %ParticipationProjection{
        task_id: e.task_id,
        user_id: e.actor_id,
        role: e.payload["role"],
        joined_at: e.occurred_at
      },
      on_conflict: [
        set: [role: e.payload["role"], joined_at: e.occurred_at, left_at: nil]
      ],
      conflict_target: [:task_id, :user_id]
    )

    :ok
  end

  # Leaving the active role extinguishes the wait and the estimate
  # alike — no separate event, the exit itself is the fact (017).
  defp handle(%Event{type: "participation_left"} = e) do
    update_participation!(e,
      left_at: e.occurred_at,
      waiting_on: nil,
      waiting_since: nil,
      estimate_date: nil,
      estimate_since: nil
    )
  end

  defp handle(%Event{type: "role_changed"} = e) do
    changes =
      case e.payload["to"] do
        "observer" ->
          [
            role: "observer",
            waiting_on: nil,
            waiting_since: nil,
            estimate_date: nil,
            estimate_since: nil
          ]

        role ->
          [role: role]
      end

    update_participation!(e, changes)
  end

  # -- Waiting ---------------------------------------------------------------

  defp handle(%Event{type: "waiting"} = e) do
    update_participation!(e,
      waiting_on: Map.take(e.payload, ["on", "ref", "description"]),
      waiting_since: e.occurred_at
    )
  end

  # The event actor is the participant whose waiting got resolved; who
  # actually resolved it (a person or an integration) is payload["resolved_by"].
  defp handle(%Event{type: "waiting_resolved"} = e) do
    update_participation!(e, waiting_on: nil, waiting_since: nil)
  end

  # -- Estimates -------------------------------------------------------------

  # A revision is the same event with a new date; a null date is the
  # honest "I no longer know" and clears the estimate (017).
  defp handle(%Event{type: "estimated"} = e) do
    case e.payload["date"] do
      nil ->
        update_participation!(e, estimate_date: nil, estimate_since: nil)

      date ->
        update_participation!(e,
          estimate_date: Date.from_iso8601!(date),
          estimate_since: e.occurred_at
        )
    end
  end

  # -- Invitations -----------------------------------------------------------

  defp handle(%Event{type: "invited"} = e) do
    Repo.insert!(%InvitationProjection{
      invitation_id: e.payload["invitation_id"],
      task_id: e.task_id,
      invitee_id: e.payload["invitee_id"],
      invited_by: e.actor_id,
      state: "pending",
      context: e.payload["context"],
      invited_at: e.occurred_at
    })

    :ok
  end

  defp handle(%Event{type: "invite_accepted"} = e) do
    update_invitation!(e.payload["invitation_id"], state: "accepted")
  end

  defp handle(%Event{type: "invite_declined"} = e) do
    update_invitation!(e.payload["invitation_id"], state: "declined")
  end

  defp handle(%Event{type: "invite_redirected"} = e) do
    update_invitation!(e.payload["invitation_id"],
      state: "redirected",
      redirected_to: e.payload["to_user_id"]
    )
  end

  # -- Links -----------------------------------------------------------------

  defp handle(%Event{type: "linked"} = e) do
    {needed_by, depends_on} =
      case e.payload["direction"] do
        "needs_other" -> {e.task_id, e.payload["other_task_id"]}
        "needed_by_other" -> {e.payload["other_task_id"], e.task_id}
        other -> Repo.rollback({:invalid_link_direction, other})
      end

    Repo.insert!(%LinkProjection{
      needed_by_task_id: needed_by,
      depends_on_task_id: depends_on,
      kind: e.payload["kind"]
    })

    if e.payload["kind"] == "hard" and hard_cycle?(needed_by) do
      Repo.rollback(:hard_link_cycle)
    end

    :ok
  end

  defp handle(%Event{type: "unlinked"} = e) do
    other = e.payload["other_task_id"]

    from(l in LinkProjection,
      where:
        (l.needed_by_task_id == ^e.task_id and l.depends_on_task_id == ^other) or
          (l.needed_by_task_id == ^other and l.depends_on_task_id == ^e.task_id)
    )
    |> Repo.delete_all()

    :ok
  end

  # -- Files -----------------------------------------------------------------

  defp handle(%Event{type: "file_attached"} = e) do
    Repo.insert!(%AttachmentProjection{
      attachment_id: e.payload["attachment_id"],
      task_id: e.task_id,
      filename: e.payload["filename"],
      size: e.payload["size"],
      content_type: e.payload["content_type"],
      storage_key: e.payload["storage_key"],
      attached_by: e.actor_id,
      attached_at: e.occurred_at
    })

    :ok
  end

  # The fact remains, the content leaves ordinary access: the row keeps
  # the name for the history, downloads check `removed_at`. Erasing the
  # blob is the command layer's job — no I/O inside the transaction.
  defp handle(%Event{type: "file_removed"} = e) do
    update_attachment!(e.payload["attachment_id"], removed_at: e.occurred_at)
  end

  # Redacting a file's attach event is the file analogue of
  # content_redacted (docs/attachments.md): the download must die with
  # the name. For every other target redaction only changes how the
  # journal is read.
  defp handle(%Event{type: "content_redacted"} = e) do
    case Repo.get(Event, e.payload["target_event_id"] || 0) do
      %Event{type: "file_attached"} = target ->
        update_attachment!(target.payload["attachment_id"], removed_at: e.occurred_at)

      _ ->
        :ok
    end
  end

  # -- Events without a projection of their own ------------------------------

  # Time and comments are read from the journal; scope_extended is a note
  # in the history; content revision affects how the journal is read,
  # not the current task state.
  defp handle(%Event{type: type})
       when type in ~w(noted_time time_corrected commented content_revised
                       scope_extended) do
    :ok
  end

  # -- Internals -------------------------------------------------------------

  defp bump_activity!(%Event{} = e) do
    {count, _} =
      from(t in TaskProjection, where: t.task_id == ^e.task_id)
      |> Repo.update_all(set: [last_activity_at: e.occurred_at])

    if count == 0, do: Repo.rollback(:task_not_found)
    :ok
  end

  defp update_task!(task_id, changes) do
    from(t in TaskProjection, where: t.task_id == ^task_id)
    |> Repo.update_all(set: changes)

    :ok
  end

  defp update_participation!(%Event{} = e, changes) do
    {count, _} =
      from(p in ParticipationProjection,
        where: p.task_id == ^e.task_id and p.user_id == ^e.actor_id
      )
      |> Repo.update_all(set: changes)

    if count == 0, do: Repo.rollback(:not_a_participant)
    :ok
  end

  defp update_attachment!(attachment_id, changes) do
    {count, _} =
      from(a in AttachmentProjection, where: a.attachment_id == ^attachment_id)
      |> Repo.update_all(set: changes)

    if count == 0, do: Repo.rollback(:file_not_found)
    :ok
  end

  defp update_invitation!(invitation_id, changes) do
    {count, _} =
      from(i in InvitationProjection, where: i.invitation_id == ^invitation_id)
      |> Repo.update_all(set: changes)

    if count == 0, do: Repo.rollback(:invitation_not_found)
    :ok
  end

  # A cycle exists when, after inserting the edge, the task is reachable
  # from itself over hard "depends on" edges. Checked inside the
  # transaction — the inserted edge is already visible.
  defp hard_cycle?(task_id) do
    {:ok, uuid} = Ecto.UUID.dump(task_id)

    %{rows: rows} =
      Repo.query!(
        """
        WITH RECURSIVE reach(task_id) AS (
          SELECT depends_on_task_id FROM link_projection
          WHERE needed_by_task_id = $1 AND kind = 'hard'
          UNION
          SELECT l.depends_on_task_id FROM link_projection l
          JOIN reach r ON l.needed_by_task_id = r.task_id
          WHERE l.kind = 'hard'
        )
        SELECT 1 FROM reach WHERE task_id = $1 LIMIT 1
        """,
        [uuid]
      )

    rows != []
  end
end
