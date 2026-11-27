defmodule Sponte.Coordination do
  @moduledoc """
  The command layer — the single door for actions by people.

  The journal deliberately accepts any valid event from any actor:
  permissions are not its concern. This context is where permissions
  live and where composite operations are assembled (creating a task
  is two events). The web layer and future adapters call only this
  module; `Sponte.Journal` append functions are never called from the
  web layer directly.

  Every command takes the caller's `%Sponte.Accounts.Scope{}` first and
  the task `expected_version` the caller acted upon. Results:

    * `{:ok, events}` — the appended events, in order (one or two);
    * `{:error, :not_allowed}` — the caller may not do this;
    * `{:error, :version_conflict}` — passed through as is; retries are
      the caller's decision;
    * other journal errors (`:task_not_found`, `:invitation_not_found`,
      `%Ecto.Changeset{}`, ...) pass through unchanged.

  Permission checks read projections before the journal transaction.
  The read-then-append race is closed by optimistic concurrency: any
  event that could invalidate a check bumps the task version, so the
  append fails with `:version_conflict` and the caller re-reads. The
  one exception is participation in the *other* task for `link_tasks/6`
  and `unlink_tasks/4` — that race is accepted for the MVP.
  """

  import Ecto.Query

  alias Sponte.Accounts.{Scope, User}
  alias Sponte.Board.Visibility
  alias Sponte.Circles.{CircleProjection, MembershipProjection}
  alias Sponte.{Journal, Storage}

  alias Sponte.Journal.{
    AttachmentProjection,
    Event,
    InvitationProjection,
    ParticipationProjection,
    TaskProjection
  }

  alias Sponte.Repo

  @doc "The file size limit in bytes — an instance setting (task 039, `Sponte.FileLimits`)."
  def max_file_size, do: Sponte.FileLimits.max_file_size()

  # -- Task lifecycle --------------------------------------------------------

  @doc """
  Creates a task from the requester's ask: `task_created` plus an
  observer join — the requester watches the picture without asking
  "so how is it going?". Any authenticated user may create a task.
  """
  def create_task(%Scope{user: %User{id: user_id}}, attrs) when is_map(attrs) do
    Journal.append_many(actor(user_id), Journal.new_id(), 0, [
      {"task_created", attrs},
      {"participation_joined", %{role: "observer"}}
    ])
  end

  @doc """
  Steps into a task as an active participant. Any authenticated user:
  entering is voluntary — that is the first principle of the product.

  One person, one participation: a current observer becomes active
  through `role_changed`, not a second join; a former participant
  joins anew (the projection revives); a current active gets
  `{:error, :already_active}` instead of a noise event.
  """
  def step_in(%Scope{user: %User{id: user_id}}, task_id, expected_version) do
    case participation(user_id, task_id) do
      %ParticipationProjection{left_at: nil, role: "active"} ->
        {:error, :already_active}

      %ParticipationProjection{left_at: nil, role: "observer"} ->
        Journal.append_many(actor(user_id), task_id, expected_version, [
          {"role_changed", %{from: "observer", to: "active"}}
        ])

      _ ->
        Journal.append_many(actor(user_id), task_id, expected_version, [
          {"participation_joined", %{role: "active"}}
        ])
    end
  end

  @doc """
  Starts watching the task (task 012, fork A): an observer join for
  anyone who is not a current participant — watching is voluntary too,
  and it is what extends requester-style visibility (digest included)
  beyond the task's author. A former participant may come back as a
  watcher; a current one gets `{:error, :already_participating}`.
  """
  def observe(%Scope{user: %User{id: user_id}}, task_id, expected_version) do
    if current?(participation(user_id, task_id)) do
      {:error, :already_participating}
    else
      Journal.append_many(actor(user_id), task_id, expected_version, [
        {"participation_joined", %{role: "observer"}}
      ])
    end
  end

  @doc """
  "My part is done" — the participant's own exit, not the task result
  (decision #1). By default the participant stays as an observer
  (`role_changed`); with `leave: true` they leave entirely
  (`participation_left`). Active participants only.
  """
  def my_part_done(%Scope{user: %User{id: user_id}}, task_id, expected_version, opts \\ []) do
    with :ok <- allow(active?(participation(user_id, task_id))) do
      event =
        if opts[:leave] do
          {"participation_left", %{}}
        else
          {"role_changed", %{from: "active", to: "observer"}}
        end

      Journal.append_many(actor(user_id), task_id, expected_version, [event])
    end
  end

  @doc """
  Declares the shared result (decision #1): distinct from a participant
  finishing their part. Remaining active participants are untouched
  (decision #2). Active participants only.
  """
  def complete_task(%Scope{user: %User{id: user_id}}, task_id, expected_version, attrs \\ %{}) do
    with :ok <- allow(active?(participation(user_id, task_id))) do
      Journal.append_many(actor(user_id), task_id, expected_version, [{"completed", attrs}])
    end
  end

  @doc """
  Reopens a task. Any participant — current or former (`left_at` does
  not matter) — or observer; a reason is mandatory and the reopener does
  not become an active participant (decision #3).
  """
  def reopen_task(%Scope{user: %User{id: user_id}}, task_id, expected_version, reason) do
    with :ok <- allow(participation(user_id, task_id) != nil) do
      Journal.append_many(actor(user_id), task_id, expected_version, [
        {"reopened", %{reason: reason}}
      ])
    end
  end

  @doc """
  Archives a completed task. Any current participant; an open task
  returns `{:error, :task_not_completed}`.
  """
  def archive_task(%Scope{user: %User{id: user_id}}, task_id, expected_version) do
    with :ok <- allow(current?(participation(user_id, task_id))),
         :ok <- ensure_completed(task_id) do
      Journal.append_many(actor(user_id), task_id, expected_version, [{"archived", %{}}])
    end
  end

  @doc """
  Changes the title. Active participants plus the author of
  `task_created`: the requester refines the wording as work reveals it,
  and the observer role is no obstacle to that.
  """
  def change_title(%Scope{user: %User{id: user_id}}, task_id, expected_version, title) do
    with :ok <- allow(editor?(user_id, task_id)) do
      Journal.append_many(actor(user_id), task_id, expected_version, [
        {"title_changed", %{title: title}}
      ])
    end
  end

  @doc "Changes the description. Same rule as `change_title/4`."
  def change_description(%Scope{user: %User{id: user_id}}, task_id, expected_version, description) do
    with :ok <- allow(editor?(user_id, task_id)) do
      Journal.append_many(actor(user_id), task_id, expected_version, [
        {"description_changed", %{description: description}}
      ])
    end
  end

  @doc """
  The circle holder's reasoned entry (task 024, docs/org-lens.md):
  opens the task to the actor as an ordinary observer, with a
  mandatory reason recorded in the task's journal for everyone
  involved to see. Self-service with a trace — no approvals, no queue.

  The right is purely mechanical: the actor holds a circle whose
  current member is an active participant of this open task, and the
  actor is not involved themselves (`Sponte.Board.Visibility`, read
  only). Several qualifying circles grant the same single right; all
  of them go into the event's `circle_ids` — the grounds are recorded,
  not chosen. A blank reason is refused with
  `{:error, :reason_required}`; a missing right with
  `{:error, :not_allowed}` — uniformly, so the refusal itself tells
  nothing about what is behind the door.

  One accepted race, like the `link_tasks/6` one: a member leaving the
  circle between the check and the append is not closed by the task's
  optimistic concurrency (circle events do not bump task versions).
  The entry still records the grounds as checked.
  """
  def enter_by_circle(%Scope{user: %User{id: user_id}} = scope, task_id, expected_version, reason) do
    reason = String.trim(reason || "")

    with :ok <- ensure_reason(reason),
         :ok <- allow(open_task?(task_id)),
         :ok <- allow(not Visibility.visible?(scope, task_id)),
         {:ok, circle_ids} <- entry_right(user_id, task_id) do
      Journal.append_many(actor(user_id), task_id, expected_version, [
        {"circle_entry", %{role: "observer", reason: reason, circle_ids: circle_ids}}
      ])
    end
  end

  defp ensure_reason(""), do: {:error, :reason_required}
  defp ensure_reason(_reason), do: :ok

  defp open_task?(task_id) do
    case Repo.get(TaskProjection, task_id) do
      %TaskProjection{open: true, archived_at: nil} -> true
      _ -> false
    end
  end

  # Every circle the actor holds whose current member is an active
  # participant of the task — the mechanical right, exactly what the
  # lens shows as an anonymous row (023).
  defp entry_right(user_id, task_id) do
    case from(c in CircleProjection,
           join: m in MembershipProjection,
           on: m.circle_id == c.circle_id and m.state == "member",
           join: p in ParticipationProjection,
           on: p.user_id == m.user_id,
           where:
             c.holder_id == ^user_id and p.task_id == ^task_id and
               p.role == "active" and is_nil(p.left_at),
           select: c.circle_id,
           distinct: true,
           order_by: c.circle_id
         )
         |> Repo.all() do
      [] -> {:error, :not_allowed}
      circle_ids -> {:ok, circle_ids}
    end
  end

  # -- Invitations -----------------------------------------------------------

  @doc """
  Invites a person into the task. Any current participant, active or
  observer. `context` is the inviter's free-text "why you".
  """
  def invite(
        %Scope{user: %User{id: user_id}},
        task_id,
        expected_version,
        invitee_id,
        context \\ nil
      ) do
    with :ok <- allow(current?(participation(user_id, task_id))) do
      Journal.append_many(actor(user_id), task_id, expected_version, [
        {"invited", %{invitation_id: Journal.new_id(), invitee_id: invitee_id, context: context}}
      ])
    end
  end

  @doc """
  Accepts an invitation: `invite_accepted` plus an active join, in one
  atomic append — an accepted invitation cannot exist without the join.
  Only the invitee, only while pending.
  """
  def accept_invitation(%Scope{user: %User{id: user_id}}, invitation_id, expected_version) do
    with {:ok, inv} <- pending_invitation_for(invitation_id, user_id) do
      Journal.append_many(actor(user_id), inv.task_id, expected_version, [
        {"invite_accepted", %{invitation_id: invitation_id}},
        {"participation_joined", %{role: "active"}}
      ])
    end
  end

  @doc "Declines an invitation. Only the invitee, only while pending."
  def decline_invitation(%Scope{user: %User{id: user_id}}, invitation_id, expected_version) do
    with {:ok, inv} <- pending_invitation_for(invitation_id, user_id) do
      Journal.append_many(actor(user_id), inv.task_id, expected_version, [
        {"invite_declined", %{invitation_id: invitation_id}}
      ])
    end
  end

  @doc """
  Redirects an invitation: the old one becomes `redirected` and a new
  invitation (new `invitation_id`, `invited_by` = the redirecting
  person, context carried over) is born in the same atomic append.
  Only the invitee, only while pending.
  """
  def redirect_invitation(
        %Scope{user: %User{id: user_id}},
        invitation_id,
        expected_version,
        to_user_id
      ) do
    with {:ok, inv} <- pending_invitation_for(invitation_id, user_id) do
      Journal.append_many(actor(user_id), inv.task_id, expected_version, [
        {"invite_redirected", %{invitation_id: invitation_id, to_user_id: to_user_id}},
        {"invited",
         %{invitation_id: Journal.new_id(), invitee_id: to_user_id, context: inv.context}}
      ])
    end
  end

  # -- Waiting and work notes ------------------------------------------------

  @doc """
  Declares a personal wait ("waiting for accounting to reply").
  Active participants only — an observer does not wait.
  """
  def declare_waiting(%Scope{user: %User{id: user_id}}, task_id, expected_version, attrs)
      when is_map(attrs) do
    with :ok <- allow(active?(participation(user_id, task_id))) do
      Journal.append_many(actor(user_id), task_id, expected_version, [{"waiting", attrs}])
    end
  end

  @doc """
  Resolves the caller's wait. The event actor is the participant whose
  wait resolved; who actually resolved it may go into
  `attrs.resolved_by`. Active participants only; without a declared
  wait returns `{:error, :not_waiting}` — a resolve with nothing to
  resolve would be noise in the journal.
  """
  def resolve_waiting(%Scope{user: %User{id: user_id}}, task_id, expected_version, attrs \\ %{}) do
    part = participation(user_id, task_id)

    with :ok <- allow(active?(part)),
         :ok <- ensure_waiting(part) do
      Journal.append_many(actor(user_id), task_id, expected_version, [
        {"waiting_resolved", attrs}
      ])
    end
  end

  @doc """
  Declares (or revises — same event, new date) the person's own
  "I think I'll be done by" date, the voluntary planning horizon of
  docs/estimates.md. Active participants only, only about themselves —
  an observer does not estimate, mirroring "an observer does not wait".

  `nil` withdraws the estimate ("I no longer know" — an honest state),
  but only when there is one: a withdrawal with nothing to withdraw
  would be noise in the journal. A date before today is refused with
  `{:error, :estimate_in_past}` — a promise can only point ahead.
  """
  def estimate(%Scope{user: %User{id: user_id}}, task_id, expected_version, date) do
    part = participation(user_id, task_id)

    with :ok <- allow(active?(part)),
         :ok <- ensure_estimatable(part, date) do
      payload =
        case date do
          nil -> %{date: nil}
          %Date{} -> %{date: Date.to_iso8601(date)}
        end

      Journal.append_many(actor(user_id), task_id, expected_version, [{"estimated", payload}])
    end
  end

  defp ensure_estimatable(%ParticipationProjection{estimate_date: nil}, nil),
    do: {:error, :no_estimate}

  defp ensure_estimatable(_part, nil), do: :ok

  defp ensure_estimatable(_part, %Date{} = date) do
    # The command layer knows no browser (task 040): a date is in the
    # past only if it is today nowhere on Earth — earlier than yesterday
    # by UTC (UTC−12 is at most a day behind). The exact "not before
    # today" in the person's own calendar is the interface's job.
    if Date.before?(date, Date.add(Date.utc_today(), -1)),
      do: {:error, :estimate_in_past},
      else: :ok
  end

  @doc "Notes time spent — the optional light mark. Active participants only."
  def note_time(%Scope{user: %User{id: user_id}}, task_id, expected_version, attrs)
      when is_map(attrs) do
    with :ok <- allow(active?(participation(user_id, task_id))) do
      Journal.append_many(actor(user_id), task_id, expected_version, [{"noted_time", attrs}])
    end
  end

  @doc "Notes that the scope grew. Active participants only."
  def extend_scope(%Scope{user: %User{id: user_id}}, task_id, expected_version, attrs)
      when is_map(attrs) do
    with :ok <- allow(active?(participation(user_id, task_id))) do
      Journal.append_many(actor(user_id), task_id, expected_version, [{"scope_extended", attrs}])
    end
  end

  @doc "Comments. Any current participant, active or observer."
  def comment(%Scope{user: %User{id: user_id}}, task_id, expected_version, text) do
    with :ok <- allow(current?(participation(user_id, task_id))) do
      Journal.append_many(actor(user_id), task_id, expected_version, [
        {"commented", %{text: text}}
      ])
    end
  end

  # -- Files -----------------------------------------------------------------

  @doc """
  Attaches a file to the task (021, docs/attachments.md). Any current
  participant, active or observer — exactly the `comment/4` rule: the
  requester-observer attaching source documents to their ask is the key
  scenario. `meta` is `%{filename, content_type, source_path}`; size and
  sha256 come from the file itself, not from the client.

  Order is fixed: the blob goes to storage **before** the event — a
  failed append may leave an orphaned blob (acceptable, cleanup is a
  separate concern), an event without a blob must not exist. Over
  `max_file_size/0` — a soft `{:error, :file_too_large}`.

  The person's quota (task 039, `files_used/1`) is checked inside the
  journal transaction, after the lock: attachments are serialized, so
  two at once cannot both slip under it. Over the quota — a soft
  `{:error, :file_quota_exceeded}`, and the blob already stored is
  deleted at once: no event will ever point at it.
  """
  def attach_file(%Scope{user: %User{id: user_id}}, task_id, expected_version, meta)
      when is_map(meta) do
    with :ok <- allow(current?(participation(user_id, task_id))),
         {:ok, size} <- ensure_file_size(meta.source_path) do
      attachment_id = Journal.new_id()
      storage_key = attachment_id
      sha256 = file_sha256(meta.source_path)

      with :ok <- Storage.put(storage_key, meta.source_path) do
        Journal.append_many(
          actor(user_id),
          task_id,
          expected_version,
          [
            {"file_attached",
             %{
               attachment_id: attachment_id,
               filename: meta.filename,
               size: size,
               content_type: meta[:content_type],
               sha256: sha256,
               storage_key: storage_key
             }}
          ],
          precondition: fn -> within_quota(user_id, size) end
        )
        |> delete_blob_on_quota(storage_key)
      end
    end
  end

  @doc """
  The bytes a person's files take: what they attached themselves and
  is neither removed nor redacted, in every task, open or not (task 039).
  """
  def files_used(%Scope{user: %User{id: user_id}}), do: bytes_attached_by(user_id)

  defp bytes_attached_by(user_id) do
    from(a in AttachmentProjection,
      where: a.attached_by == ^user_id and is_nil(a.removed_at),
      select: type(coalesce(sum(a.size), 0), :integer)
    )
    |> Repo.one()
  end

  defp within_quota(user_id, size) do
    if bytes_attached_by(user_id) + size > Sponte.FileLimits.user_quota(),
      do: {:error, :file_quota_exceeded},
      else: :ok
  end

  # Refused for the quota, the blob will never be referenced: erase it
  # now (task 039). Other refusals keep the documented order — a blob
  # may stay orphaned (docs/attachments.md, task 021).
  defp delete_blob_on_quota({:error, :file_quota_exceeded} = error, storage_key) do
    :ok = Storage.delete(storage_key)
    error
  end

  defp delete_blob_on_quota(result, _storage_key), do: result

  @doc """
  Removes a file: the fact stays, the blob goes (docs/attachments.md).
  Only the person who attached it; a missing or already removed file is
  a soft `{:error, :file_not_found}`. The event is appended **before**
  the blob is erased — erasure is idempotent, so a crash between the
  two is repaired by any later removal attempt, never the other way
  around.
  """
  def remove_file(%Scope{user: %User{id: user_id}}, task_id, expected_version, attachment_id) do
    case Repo.get(AttachmentProjection, attachment_id) do
      %AttachmentProjection{task_id: ^task_id, removed_at: nil} = attachment ->
        with :ok <- allow(attachment.attached_by == user_id),
             {:ok, events} <-
               Journal.append_many(actor(user_id), task_id, expected_version, [
                 {"file_removed",
                  %{
                    attachment_id: attachment_id,
                    target_event_id: attach_event_id(task_id, attachment_id)
                  }}
               ]) do
          :ok = Storage.delete(attachment.storage_key)
          {:ok, events}
        end

      _ ->
        {:error, :file_not_found}
    end
  end

  defp ensure_file_size(source_path) do
    size = File.stat!(source_path).size
    if size > max_file_size(), do: {:error, :file_too_large}, else: {:ok, size}
  end

  # Not a traversal: `path` is the LiveView upload temp file. Holds only
  # while the sole caller of `attach_file/4` is `SponteWeb.TaskLive`
  # passing the path from `consume_uploaded_entries/3`.
  # Review trigger: a second caller of `attach_file/4` or the first
  # integration (follow-up 27). Owner: Igor. Review by: 2027-05-21.
  # sobelow_skip ["Traversal.FileModule"]
  defp file_sha256(path) do
    path
    |> File.stream!(65_536)
    |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
  end

  # The removal event references the attach event, as the task defines;
  # the pair (task_id, attachment_id) pins exactly one such event.
  defp attach_event_id(task_id, attachment_id) do
    from(e in Event,
      where:
        e.task_id == ^task_id and e.type == "file_attached" and
          fragment("? ->> 'attachment_id'", e.payload) == ^attachment_id,
      select: e.event_id
    )
    |> Repo.one!()
  end

  # -- Links -----------------------------------------------------------------

  @doc """
  Links two tasks. Any current participant of either task. `kind` is
  `"hard"` or `"soft"`, `direction` — `"needs_other"` or
  `"needed_by_other"` relative to `task_id`.
  """
  def link_tasks(
        %Scope{user: %User{id: user_id}},
        task_id,
        expected_version,
        other_task_id,
        kind,
        direction
      ) do
    with :ok <- allow(participant_of_either?(user_id, task_id, other_task_id)) do
      Journal.append_many(actor(user_id), task_id, expected_version, [
        {"linked", %{other_task_id: other_task_id, kind: kind, direction: direction}}
      ])
    end
  end

  @doc "Removes a link. Any current participant of either task."
  def unlink_tasks(%Scope{user: %User{id: user_id}}, task_id, expected_version, other_task_id) do
    with :ok <- allow(participant_of_either?(user_id, task_id, other_task_id)) do
      Journal.append_many(actor(user_id), task_id, expected_version, [
        {"unlinked", %{other_task_id: other_task_id}}
      ])
    end
  end

  # -- Content revision ------------------------------------------------------

  @doc """
  Revises earlier content, keeping the version history. Only the author
  of the original event (MVP). A `target_event_id` outside the task
  returns `{:error, :event_not_found}`.
  """
  def revise_content(
        %Scope{user: %User{id: user_id}},
        task_id,
        expected_version,
        target_event_id,
        new_text
      ) do
    with {:ok, _target} <- authored_event(target_event_id, task_id, user_id) do
      Journal.append_many(actor(user_id), task_id, expected_version, [
        {"content_revised", %{target_event_id: target_event_id, new_text: new_text}}
      ])
    end
  end

  @doc """
  Redacts earlier content (a secret, personal data): the fact "existed,
  hidden when and why" remains, the content leaves ordinary access.
  Only the author of the original event (MVP; wider rights — after MVP).
  """
  def redact_content(
        %Scope{user: %User{id: user_id}},
        task_id,
        expected_version,
        target_event_id,
        reason
      ) do
    with {:ok, target} <- authored_event(target_event_id, task_id, user_id),
         {:ok, events} <-
           Journal.append_many(actor(user_id), task_id, expected_version, [
             {"content_redacted", %{target_event_id: target_event_id, reason: reason}}
           ]) do
      # Redacting a file hides the name *and* the content: the blob is
      # erased once the event is committed — same order as removal
      # (event first, idempotent erasure after).
      if target.type == "file_attached" do
        :ok = Storage.delete(target.payload["storage_key"])
      end

      {:ok, events}
    end
  end

  # -- Permission internals --------------------------------------------------

  defp actor(user_id), do: %{actor_id: user_id, actor_kind: "user"}

  defp allow(true), do: :ok
  defp allow(false), do: {:error, :not_allowed}

  defp participation(user_id, task_id) do
    Repo.get_by(ParticipationProjection, task_id: task_id, user_id: user_id)
  end

  defp current?(%ParticipationProjection{left_at: nil}), do: true
  defp current?(_), do: false

  defp active?(%ParticipationProjection{role: "active", left_at: nil}), do: true
  defp active?(_), do: false

  defp ensure_waiting(%ParticipationProjection{waiting_on: nil}), do: {:error, :not_waiting}
  defp ensure_waiting(_), do: :ok

  defp editor?(user_id, task_id) do
    active?(participation(user_id, task_id)) or task_creator?(user_id, task_id)
  end

  defp task_creator?(user_id, task_id) do
    from(e in Event,
      where: e.task_id == ^task_id and e.type == "task_created" and e.actor_id == ^user_id
    )
    |> Repo.exists?()
  end

  defp participant_of_either?(user_id, task_id, other_task_id) do
    current?(participation(user_id, task_id)) or current?(participation(user_id, other_task_id))
  end

  defp pending_invitation_for(invitation_id, user_id) do
    case Repo.get(InvitationProjection, invitation_id) do
      nil -> {:error, :invitation_not_found}
      %InvitationProjection{invitee_id: ^user_id, state: "pending"} = inv -> {:ok, inv}
      %InvitationProjection{} -> {:error, :not_allowed}
    end
  end

  defp authored_event(target_event_id, task_id, user_id) do
    case Repo.get(Event, target_event_id) do
      %Event{task_id: ^task_id} = event ->
        if event.actor_id == user_id, do: {:ok, event}, else: {:error, :not_allowed}

      _ ->
        {:error, :event_not_found}
    end
  end

  defp ensure_completed(task_id) do
    case Repo.get(TaskProjection, task_id) do
      %TaskProjection{open: false} -> :ok
      %TaskProjection{} -> {:error, :task_not_completed}
      nil -> {:error, :task_not_found}
    end
  end
end
