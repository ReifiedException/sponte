defmodule SponteWeb.TaskLive do
  @moduledoc """
  The task page: the shared context and the history. On top of the
  head, picture and "who's in" blocks (003) it shows "Links", "What
  happened" and the sticky action panel — composition, vocabulary and
  behavior follow `TaskView` in `design/board-prototype-v2.jsx`.

  Action visibility mirrors `Sponte.Coordination` permissions, and
  every command goes through that module with the task version the
  viewer saw — a concurrent change surfaces as a human flash and a
  re-read, never a lost update. History rendering respects revisions
  and redactions: a revised event shows its latest text, a redacted
  one never reaches the HTML (see `SponteWeb.Vocabulary.history_line/2`).

  The comment form lives in the same action row and is available to
  every current participant, active or observer — including on a
  completed task, where discussing the result is legitimate. Inviting
  works the same way: any current participant can call someone in, and
  the candidate list excludes people already in the task or already
  holding a pending invitation.

  Visibility (task 020): `Board.task_view/3` returns `nil` for a task
  the viewer does not see, and the mount answers exactly as it does
  for a missing id — the same redirect, no "no access" that would
  confirm existence. The page also shows the whole circle of
  visibility (former participants, invitations with their fate) and
  renders a link across the boundary as a fact without a title.
  """

  use SponteWeb, :live_view

  # Explicit refusal even if the live_session hooks are skipped
  # (EEF-CVE-2026-126334 workaround, task 036); the router hook stays.
  on_mount {SponteWeb.UserAuth, :require_authenticated}

  import SponteWeb.BoardComponents
  import SponteWeb.Vocabulary

  alias Sponte.Accounts
  alias Sponte.{Board, Coordination, Journal}

  @impl true
  def render(assigns) do
    ~H"""
    <div class="sponte">
      <main class="taskview">
        <div class="hdr-row">
          <.link navigate={~p"/"} class="back">{gettext("← My board")}</.link>
        </div>

        <div class="tv-head">
          <span class={"tv-state " <> state_class(@tv.picture.state)}>
            ● {state_label(@tv.picture.state)}
          </span>
          <%= if @title_form do %>
            <form class="waitform" phx-submit="edit-title">
              <input type="text" name="title" value={@tv.task.title} autofocus required />
              <button type="submit" class="sp-btn primary">{gettext("Save")}</button>
              <button type="button" class="sp-btn ghost" phx-click="title-cancel">
                {gettext("Cancel")}
              </button>
            </form>
          <% else %>
            <h1>
              {@tv.task.title}
              <button
                :if={@can_edit}
                type="button"
                class="sp-btn ghost tv-edit"
                phx-click="title-open"
              >
                {gettext("Edit")}
              </button>
            </h1>
          <% end %>
          <p class="tv-picture">{picture_line(@tv.picture, @now)}</p>
          <%= if @desc_form do %>
            <form class="waitform" phx-submit="edit-description">
              <textarea name="description" autofocus>{@tv.task.description}</textarea>
              <button type="submit" class="sp-btn primary">{gettext("Save")}</button>
              <button type="button" class="sp-btn ghost" phx-click="desc-cancel">
                {gettext("Cancel")}
              </button>
            </form>
          <% else %>
            <p :if={@tv.task.description} class="tv-desc">
              {@tv.task.description}
              <button
                :if={@can_edit}
                type="button"
                class="sp-btn ghost tv-edit"
                phx-click="desc-open"
              >
                {gettext("Edit")}
              </button>
            </p>
            <button
              :if={@can_edit and is_nil(@tv.task.description)}
              type="button"
              class="sp-btn ghost tv-edit"
              phx-click="desc-open"
            >
              {gettext("Add a description…")}
            </button>
          <% end %>
        </div>

        <section class="tv-block">
          <h3>{gettext("Who's in")}</h3>
          <p :if={@tv.horizon} class="tv-forecast">{forecast_line(@tv.horizon)}</p>
          <ul class="people">
            <li :for={p <- @tv.participants}>
              <span class="p-name">{name_of(@names, p.user_id)}</span>
              <span class="p-role">{role_line(p)}</span>
              <span :if={p.estimate_date} class="p-est">{estimate_line(p)}</span>
              <%= if @tv.task.open and @i_am_active and p.user_id == @current_scope.user.id do %>
                <%= if @est_form do %>
                  <form class="waitform" phx-submit="estimate">
                    <input
                      type="date"
                      name="date"
                      value={p.estimate_date && Date.to_iso8601(p.estimate_date)}
                      min={Date.to_iso8601(DateTime.to_date(@now))}
                      required
                    />
                    <button type="submit" class="sp-btn primary">{gettext("Save")}</button>
                    <button
                      :if={p.estimate_date}
                      type="button"
                      class="sp-btn ghost"
                      phx-click="estimate-clear"
                    >
                      {gettext("I no longer know")}
                    </button>
                    <button type="button" class="sp-btn ghost" phx-click="estimate-cancel">
                      {gettext("Cancel")}
                    </button>
                  </form>
                <% else %>
                  <button
                    type="button"
                    class="sp-btn ghost tv-edit"
                    phx-click="estimate-open"
                  >
                    {if p.estimate_date,
                      do: gettext("Edit"),
                      else: gettext("I think I'll be done by…")}
                  </button>
                <% end %>
              <% end %>
            </li>
          </ul>
          <div
            :if={@tv.circle.former != [] or @tv.circle.invited != []}
            class="tv-circle"
            id="circle"
          >
            <h4>{gettext("They also see this task")}</h4>
            <ul class="people">
              <li :for={f <- @tv.circle.former}>
                <span class="p-name">{name_of(@names, f.user_id)}</span>
                <span class="p-role">{gettext("no longer in the task")}</span>
              </li>
              <li :for={i <- @tv.circle.invited}>
                <span class="p-name">{name_of(@names, i.invitee_id)}</span>
                <span class="p-role">{invitation_fate(i.state)}</span>
              </li>
            </ul>
          </div>
        </section>

        <section :if={@tv.links != []} class="tv-block" id="links">
          <h3>{gettext("Links")}</h3>
          <p :for={l <- @tv.links} class="sp-link">
            <%= if l.other_title do %>
              {link_line(l.kind, l.direction)}
              <.link navigate={~p"/tasks/#{l.other_task_id}"}><em>{l.other_title}</em></.link>
            <% else %>
              {hidden_link_line(l.kind, l.direction)}
            <% end %>
            <button
              :if={@i_am_participant}
              type="button"
              class="sp-btn ghost tv-edit"
              phx-click="unlink"
              phx-value-other={l.other_task_id}
            >
              {gettext("Remove the link")}
            </button>
          </p>
        </section>

        <section :if={@tv.files != []} class="tv-block" id="files">
          <h3>{gettext("Files")}</h3>
          <p :for={f <- @tv.files} class="file">
            <a href={~p"/tasks/#{@task_id}/files/#{f.attachment_id}"} class="file-name">
              {f.filename}
            </a>
            <span class="file-meta">
              {file_size(f.size)} · {name_of(@names, f.attached_by)} · {age(f.attached_at, @now)}
            </span>
            <button
              :if={f.attached_by == @current_scope.user.id}
              type="button"
              class="sp-btn ghost tv-edit"
              phx-click="remove-file"
              phx-value-id={f.attachment_id}
            >
              {gettext("Remove the file")}
            </button>
          </p>
        </section>

        <section class="tv-block" id="history">
          <h3>{gettext("What happened")}</h3>
          <ul class="history">
            <li :for={e <- @events} id={"event-#{e.event_id}"}>
              <span class="h-when">{age(e.occurred_at, @now)}</span>
              <span class="h-what">
                <b>{history_actor(e, @history_ctx)}</b>
                <%= if entry_grounds = visible_entry_grounds(e, @history_ctx) do %>
                  {circle_entry_row(e, entry_grounds, @history_ctx)}
                <% else %>
                  {history_line(e, @history_ctx)}
                <% end %>
              </span>
            </li>
          </ul>
        </section>

        <div class="actions">
          <%= cond do %>
            <% @comment_form -> %>
              <form class="waitform" phx-submit="comment">
                <textarea
                  name="text"
                  placeholder={gettext("What do you want to say? e.g. a summary of the vendor call")}
                  autofocus
                  required
                ></textarea>
                <button type="submit" class="sp-btn primary">{gettext("Send")}</button>
                <button type="button" class="sp-btn ghost" phx-click="comment-cancel">
                  {gettext("Cancel")}
                </button>
              </form>
            <% @invite_form -> %>
              <form class="waitform" phx-submit="invite">
                <%= if @invite_candidates == [] do %>
                  <span class="hint">
                    {gettext("No one to invite: everyone is already in or invited.")}
                  </span>
                <% else %>
                  <span class="redir-label">{gettext("To:")}</span>
                  <select name="invitee">
                    <option :for={u <- @invite_candidates} value={u.id}>{display_name(u)}</option>
                  </select>
                  <textarea
                    name="context"
                    placeholder={gettext("Why this person? Scope and timing in a couple of words")}
                  ></textarea>
                  <button type="submit" class="sp-btn primary">{gettext("Invite")}</button>
                <% end %>
                <button type="button" class="sp-btn ghost" phx-click="invite-cancel">
                  {gettext("Cancel")}
                </button>
              </form>
            <% @link_form -> %>
              <form class="waitform" phx-submit="link">
                <%= if @link_candidates == [] do %>
                  <span class="hint">{gettext("Nothing to link with yet.")}</span>
                <% else %>
                  <select name="other">
                    <option :for={t <- @link_candidates} value={t.task_id}>{t.title}</option>
                  </select>
                  <select name="how">
                    <option value="hard_needs">
                      {gettext("This one can't finish before the chosen task")}
                    </option>
                    <option value="hard_needed">
                      {gettext("The chosen task can't finish before this one")}
                    </option>
                    <option value="soft_needs">
                      {gettext("The chosen task's result feeds this one")}
                    </option>
                    <option value="soft_needed">
                      {gettext("This one's result feeds the chosen task")}
                    </option>
                  </select>
                  <button type="submit" class="sp-btn primary">{gettext("Link")}</button>
                <% end %>
                <button type="button" class="sp-btn ghost" phx-click="link-cancel">
                  {gettext("Cancel")}
                </button>
              </form>
            <% @file_form -> %>
              <form id="file-form" class="waitform" phx-submit="attach" phx-change="validate-file">
                <.live_file_input upload={@uploads.file} />
                <span :for={err <- all_upload_errors(@uploads.file)} class="hint">
                  {upload_failure(err)}
                </span>
                <button type="submit" class="sp-btn primary">{gettext("Attach")}</button>
                <button type="button" class="sp-btn ghost" phx-click="file-cancel">
                  {gettext("Cancel")}
                </button>
              </form>
            <% @wait_form -> %>
              <form class="waitform" phx-submit="declare-wait">
                <input
                  type="text"
                  name="what"
                  placeholder={gettext("What are you waiting on? e.g. a reply from accounting")}
                  autofocus
                  required
                />
                <select name="ref">
                  <option value="">{gettext("Waiting on someone here? (optional)")}</option>
                  <option :for={user_id <- @wait_targets} value={user_id}>
                    {name_of(@names, user_id)}
                  </option>
                </select>
                <button type="submit" class="sp-btn primary">{gettext("Declare")}</button>
                <button type="button" class="sp-btn ghost" phx-click="wait-cancel">
                  {gettext("Cancel")}
                </button>
              </form>
            <% @reopen_form -> %>
              <form class="waitform" phx-submit="reopen">
                <input
                  type="text"
                  name="reason"
                  placeholder={gettext("Reason — required")}
                  autofocus
                  required
                />
                <button type="submit" class="sp-btn primary">{gettext("Reopen")}</button>
                <button type="button" class="sp-btn ghost" phx-click="reopen-cancel">
                  {gettext("Cancel")}
                </button>
              </form>
            <% true -> %>
              <button
                :if={@tv.task.open and not @i_am_active}
                type="button"
                class="sp-btn primary"
                phx-click="step-in"
              >
                {gettext("Step in")}
              </button>
              <button
                :if={@tv.task.open and not @i_am_participant}
                type="button"
                class="sp-btn"
                phx-click="observe"
              >
                {gettext("Watch")}
              </button>
              <%= if @tv.task.open and @i_am_active do %>
                <%= if @my_wait do %>
                  <button type="button" class="sp-btn primary" phx-click="resolve-wait">
                    {gettext("Got it: %{what}", what: @my_wait["description"])}
                  </button>
                <% else %>
                  <button type="button" class="sp-btn" phx-click="wait-open">
                    {gettext("I'm waiting on…")}
                  </button>
                  <button type="button" class="sp-btn" phx-click="part-done">
                    {gettext("My part is done")}
                  </button>
                  <button type="button" class="sp-btn primary" phx-click="complete">
                    {gettext("Complete the task")}
                  </button>
                <% end %>
              <% end %>
              <button
                :if={not @tv.task.open and @can_reopen}
                type="button"
                class="sp-btn"
                phx-click="reopen-open"
              >
                {gettext("Reopen…")}
              </button>
              <button :if={@i_am_participant} type="button" class="sp-btn" phx-click="invite-open">
                {gettext("Invite…")}
              </button>
              <button :if={@i_am_participant} type="button" class="sp-btn" phx-click="link-open">
                {gettext("Link…")}
              </button>
              <button :if={@i_am_participant} type="button" class="sp-btn" phx-click="comment-open">
                {gettext("Comment…")}
              </button>
              <button :if={@i_am_participant} type="button" class="sp-btn" phx-click="file-open">
                {gettext("Attach a file…")}
              </button>
          <% end %>
        </div>
      </main>
      <.toast flash={@flash} />
    </div>
    """
  end

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    socket =
      socket
      |> assign(
        wait_form: false,
        reopen_form: false,
        comment_form: false,
        invite_form: false,
        title_form: false,
        desc_form: false,
        link_form: false,
        est_form: false,
        file_form: false,
        invite_candidates: [],
        link_candidates: []
      )
      |> allow_upload(:file,
        accept: :any,
        max_entries: 1,
        max_file_size: Coordination.max_file_size()
      )

    with {:ok, task_id} <- Ecto.UUID.cast(id),
         %{} = socket <- load_task(assign(socket, :task_id, task_id)) do
      if connected?(socket) do
        Phoenix.PubSub.subscribe(Sponte.PubSub, Journal.pubsub_topic())
      end

      {:ok, socket}
    else
      _ -> {:ok, push_navigate(socket, to: ~p"/")}
    end
  end

  @impl true
  def handle_info({:journal, :appended}, socket) do
    case load_task(socket) do
      %{} = socket -> {:noreply, socket}
      # The task got archived while being watched — back to the board.
      nil -> {:noreply, push_navigate(socket, to: ~p"/")}
    end
  end

  @impl true
  def handle_event("wait-open", _params, socket),
    do: {:noreply, assign(socket, :wait_form, true)}

  def handle_event("wait-cancel", _params, socket),
    do: {:noreply, assign(socket, :wait_form, false)}

  def handle_event("reopen-open", _params, socket),
    do: {:noreply, assign(socket, :reopen_form, true)}

  def handle_event("reopen-cancel", _params, socket),
    do: {:noreply, assign(socket, :reopen_form, false)}

  def handle_event("invite-open", _params, socket) do
    {:noreply,
     assign(socket,
       invite_form: true,
       invite_candidates:
         Board.invite_candidates(socket.assigns.current_scope, socket.assigns.task_id)
     )}
  end

  def handle_event("invite-cancel", _params, socket),
    do: {:noreply, assign(socket, :invite_form, false)}

  def handle_event("invite", %{"invitee" => invitee_id} = params, socket) do
    # Only someone from the freshly read candidate list; a forged or
    # stale id is silently dropped.
    if Enum.any?(socket.assigns.invite_candidates, &(&1.id == invitee_id)) do
      context = presence(params["context"])

      # No toast: the "invites N" history row is feedback enough (005).
      run(socket, nil, fn scope, task, v ->
        Coordination.invite(scope, task, v, invitee_id, context)
      end)
    else
      {:noreply, socket}
    end
  end

  def handle_event("invite", _params, socket), do: {:noreply, socket}

  def handle_event("comment-open", _params, socket),
    do: {:noreply, assign(socket, :comment_form, true)}

  def handle_event("comment-cancel", _params, socket),
    do: {:noreply, assign(socket, :comment_form, false)}

  def handle_event("comment", %{"text" => text}, socket) do
    case String.trim(text) do
      "" ->
        {:noreply, socket}

      text ->
        # No toast: the fresh history row is feedback enough.
        run(socket, nil, fn scope, task, v -> Coordination.comment(scope, task, v, text) end)
    end
  end

  def handle_event("declare-wait", %{"what" => what} = params, socket) do
    case String.trim(what) do
      "" ->
        {:noreply, socket}

      what ->
        attrs = wait_attrs(what, params["ref"], socket)

        run(socket, gettext("Your wait is visible to everyone in the task"), fn scope, task, v ->
          Coordination.declare_waiting(scope, task, v, attrs)
        end)
    end
  end

  def handle_event("resolve-wait", _params, socket) do
    run(
      socket,
      gettext("Wait closed — you're back at work"),
      &Coordination.resolve_waiting/3
    )
  end

  def handle_event("link-open", _params, socket) do
    {:noreply,
     assign(socket,
       link_form: true,
       link_candidates:
         Board.link_candidates(socket.assigns.current_scope, socket.assigns.task_id)
     )}
  end

  def handle_event("link-cancel", _params, socket),
    do: {:noreply, assign(socket, :link_form, false)}

  def handle_event("link", %{"other" => other, "how" => how}, socket) do
    # Only a task from the freshly read candidate list and one of the
    # four phrases; a forged or stale value is silently dropped.
    with true <- Enum.any?(socket.assigns.link_candidates, &(&1.task_id == other)),
         {kind, direction} <- link_kind(how) do
      # No toast: the "links this task" history row is feedback enough.
      run(socket, nil, fn scope, task, v ->
        Coordination.link_tasks(scope, task, v, other, kind, direction)
      end)
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("unlink", %{"other" => other}, socket) do
    if Enum.any?(socket.assigns.tv.links, &(&1.other_task_id == other)) do
      run(socket, nil, fn scope, task, v ->
        Coordination.unlink_tasks(scope, task, v, other)
      end)
    else
      {:noreply, socket}
    end
  end

  def handle_event("file-open", _params, socket),
    do: {:noreply, assign(socket, :file_form, true)}

  def handle_event("file-cancel", _params, socket),
    do: {:noreply, assign(socket, :file_form, false)}

  def handle_event("validate-file", _params, socket), do: {:noreply, socket}

  def handle_event("attach", _params, socket) do
    %{current_scope: scope, task_id: task_id, version: version} = socket.assigns

    # The blob must be read inside the consume callback — the temp file
    # is gone right after — so the command runs here, not through run/3.
    results =
      consume_uploaded_entries(socket, :file, fn %{path: path}, entry ->
        {:ok,
         Coordination.attach_file(scope, task_id, version, %{
           filename: entry.client_name,
           content_type: entry.client_type,
           source_path: path
         })}
      end)

    socket =
      case results do
        [{:ok, _events}] ->
          # No toast: the file row and the history line are feedback enough.
          assign(socket, :file_form, false)

        [{:error, :file_quota_exceeded}] ->
          used = Coordination.files_used(scope)
          put_flash(socket, :error, error_message({:file_quota_exceeded, used}))

        [{:error, reason}] ->
          put_flash(socket, :error, error_message(reason))

        [] ->
          socket
      end

    case load_task(socket) do
      %{} = socket -> {:noreply, socket}
      nil -> {:noreply, push_navigate(socket, to: ~p"/")}
    end
  end

  def handle_event("remove-file", %{"id" => attachment_id}, socket) do
    # Only a file from the freshly read list; a forged or stale id is
    # silently dropped.
    if Enum.any?(socket.assigns.tv.files, &(&1.attachment_id == attachment_id)) do
      run(socket, nil, fn scope, task, v ->
        Coordination.remove_file(scope, task, v, attachment_id)
      end)
    else
      {:noreply, socket}
    end
  end

  def handle_event("estimate-open", _params, socket),
    do: {:noreply, assign(socket, :est_form, true)}

  def handle_event("estimate-cancel", _params, socket),
    do: {:noreply, assign(socket, :est_form, false)}

  def handle_event("estimate", %{"date" => date}, socket) do
    today = socket |> SponteWeb.TimeZone.now() |> DateTime.to_date()

    # The exact "not before today" is the viewer's calendar (task 040):
    # the command layer only knows a bound valid in every zone.
    case Date.from_iso8601(date) do
      {:ok, date} -> estimate(socket, date, today)
      _ -> {:noreply, socket}
    end
  end

  def handle_event("estimate-clear", _params, socket) do
    run(socket, nil, fn scope, task, v -> Coordination.estimate(scope, task, v, nil) end)
  end

  def handle_event("title-open", _params, socket),
    do: {:noreply, assign(socket, :title_form, true)}

  def handle_event("title-cancel", _params, socket),
    do: {:noreply, assign(socket, :title_form, false)}

  def handle_event("desc-open", _params, socket),
    do: {:noreply, assign(socket, :desc_form, true)}

  def handle_event("desc-cancel", _params, socket),
    do: {:noreply, assign(socket, :desc_form, false)}

  def handle_event("edit-title", %{"title" => title}, socket) do
    case String.trim(title) do
      # a blank title is not a title — nothing is sent (006)
      "" ->
        {:noreply, socket}

      title ->
        retitle(socket, title)
    end
  end

  def handle_event("edit-description", %{"description" => description}, socket) do
    # clearing is a legitimate refinement — an empty text becomes nil
    description = presence(description)

    if description == socket.assigns.tv.task.description do
      {:noreply, assign(socket, :desc_form, false)}
    else
      run(socket, nil, fn scope, task, v ->
        Coordination.change_description(scope, task, v, description)
      end)
    end
  end

  def handle_event("step-in", _params, socket) do
    run(
      socket,
      gettext("You're in — the task is under Doing"),
      &Coordination.step_in/3
    )
  end

  def handle_event("observe", _params, socket) do
    run(
      socket,
      gettext("You're watching now — the task is in your Watching list"),
      &Coordination.observe/3
    )
  end

  def handle_event("part-done", _params, socket) do
    run(
      socket,
      gettext("Your part is done. You stayed on as a watcher"),
      &Coordination.my_part_done/3
    )
  end

  def handle_event("complete", _params, socket) do
    run(
      socket,
      gettext("Task completed. The others will see it"),
      &Coordination.complete_task/3
    )
  end

  def handle_event("reopen", %{"reason" => reason}, socket) do
    case String.trim(reason) do
      "" ->
        {:noreply, put_flash(socket, :error, gettext("Reason — required"))}

      reason ->
        run(
          socket,
          gettext("Task reopened. You did not automatically become active"),
          fn scope, task, v -> Coordination.reopen_task(scope, task, v, reason) end
        )
    end
  end

  # -- Internals -------------------------------------------------------------

  defp role_line(%{role: "active", waiting_on: nil}), do: gettext("working")

  defp role_line(%{role: "active"} = p) do
    gettext("waiting on %{what} · %{duration}",
      what: p.waiting_on["description"],
      duration: duration(p.wait_age_days)
    )
  end

  defp role_line(%{role: "observer"}), do: gettext("watching")

  # Runs a command with the version the viewer saw and re-reads the
  # task either way — a `:version_conflict` both explains itself and
  # refreshes the stale picture. A `nil` flash means success speaks
  # for itself (the fresh history row).
  defp run(socket, success_flash, command) do
    %{current_scope: scope, task_id: task_id, version: version} = socket.assigns

    socket =
      case command.(scope, task_id, version) do
        {:ok, _events} ->
          socket =
            assign(socket,
              wait_form: false,
              reopen_form: false,
              comment_form: false,
              invite_form: false,
              title_form: false,
              desc_form: false,
              link_form: false,
              est_form: false,
              file_form: false
            )

          if success_flash, do: put_flash(socket, :info, success_flash), else: socket

        {:error, reason} ->
          put_flash(socket, :error, error_message(reason))
      end

    case load_task(socket) do
      %{} = socket -> {:noreply, socket}
      nil -> {:noreply, push_navigate(socket, to: ~p"/")}
    end
  end

  # The linked rendition of an entry row: the plain phrase of
  # `history_line/2` with the circle names as links, assembled as one
  # safe fragment so the punctuation sits tight against the names.
  defp circle_entry_row(event, grounds, ctx) do
    {open, close} = quote_marks()

    links =
      grounds
      |> Enum.map(fn {circle_id, name} ->
        ["<a href=\"", ~p"/circles/#{circle_id}", "\">", open, escape(name), close, "</a>"]
      end)
      |> Enum.intersperse(", ")

    {:safe,
     [escape(circle_entry_lead(event, ctx)), " ", links, ": ", escape(event.payload["reason"])]}
  end

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

  # A circle_entry row renders its circle names as links when the
  # viewer sees them — nil falls back to the plain history_line (the
  # bare "by circle right" fact, or the redaction row: redaction wins
  # here exactly as it does inside history_line/2).
  defp visible_entry_grounds(%{type: "circle_entry"} = event, ctx) do
    if ctx.redacted[event.event_id] do
      nil
    else
      case circle_entry_grounds(event, ctx) do
        [] -> nil
        grounds -> grounds
      end
    end
  end

  defp visible_entry_grounds(_event, _ctx), do: nil

  defp estimate(socket, date, today) do
    if Date.before?(date, today) do
      {:noreply, put_flash(socket, :error, error_message(:estimate_in_past))}
    else
      # No toast: the history row is feedback enough.
      run(socket, nil, fn scope, task, v -> Coordination.estimate(scope, task, v, date) end)
    end
  end

  defp load_task(socket) do
    # Dates on the page follow the viewer's calendar (task 040).
    now = SponteWeb.TimeZone.now(socket)
    scope = socket.assigns.current_scope
    viewer_id = scope.user.id

    case Board.task_view(scope, socket.assigns.task_id, now) do
      nil ->
        nil

      tv ->
        events = Board.task_history(scope, socket.assigns.task_id)
        me = Enum.find(tv.participants, &(&1.user_id == viewer_id))

        redacted = redactions(events)
        revised = revisions(events, redacted)
        attachments = attachment_names(events, redacted)
        names = history_names(tv, events)
        titles = linked_titles(scope, events)
        circles = entry_circle_names(scope, events)

        socket
        |> assign(:page_title, tv.task.title)
        |> assign(:now, now)
        |> assign(:tv, tv)
        |> assign(:names, names)
        |> assign(:events, Enum.reverse(events))
        |> assign(:version, journal_version(events))
        |> assign(:history_ctx, %{
          names: names,
          titles: titles,
          circles: circles,
          attachments: attachments,
          revised: revised,
          redacted: redacted,
          viewer_id: viewer_id,
          now: now
        })
        |> assign(:i_am_active, me != nil and me.role == "active")
        |> assign(:i_am_participant, me != nil)
        |> assign(:can_edit, can_edit?(me, events, viewer_id))
        |> assign(:my_wait, me && me.waiting_on)
        |> assign(
          :wait_targets,
          for(p <- tv.participants, p.user_id != viewer_id, do: p.user_id)
        )
        |> assign(:can_reopen, can_reopen?(events, viewer_id))
        |> refresh_candidates(scope)
    end
  end

  # Redactions win over everything, including revisions of the
  # redacted event; a revision that is itself redacted must not
  # leak its new text either.
  defp redactions(events) do
    for e <- events, e.type == "content_redacted", into: %{} do
      {e.payload["target_event_id"], e}
    end
  end

  defp revisions(events, redacted) do
    for e <- events,
        e.type == "content_revised",
        not Map.has_key?(redacted, e.event_id),
        into: %{} do
      {e.payload["target_event_id"], e.payload["new_text"]}
    end
  end

  # Removal rows borrow the filename from the attach event; a
  # redacted attach event lends nothing.
  defp attachment_names(events, redacted) do
    for e <- events,
        e.type == "file_attached",
        not Map.has_key?(redacted, e.event_id),
        into: %{} do
      {e.payload["attachment_id"], e.payload["filename"]}
    end
  end

  defp history_names(tv, events) do
    Accounts.users_map(
      Enum.map(tv.participants, & &1.user_id) ++
        Enum.map(tv.circle.former, & &1.user_id) ++
        Enum.map(tv.circle.invited, & &1.invitee_id) ++
        Enum.map(events, & &1.actor_id) ++ mentioned_user_ids(events)
    )
  end

  defp linked_titles(scope, events) do
    events
    |> Enum.filter(&(&1.type in ["linked", "unlinked"]))
    |> Enum.map(& &1.payload["other_task_id"])
    |> then(&Board.task_titles(scope, &1))
  end

  # The grounds of reasoned entries (024): names only of circles
  # the viewer sees — the rest render as a fact without a name.
  defp entry_circle_names(scope, events) do
    events
    |> Enum.filter(&(&1.type == "circle_entry"))
    |> Enum.flat_map(&(&1.payload["circle_ids"] || []))
    |> then(&Sponte.Circles.circle_names(scope, &1))
  end

  defp journal_version(events), do: if(events == [], do: 0, else: List.last(events).version)

  # Mirror of Coordination's editor right (001): active
  # participants plus the author of task_created.
  defp can_edit?(me, events, viewer_id) do
    (me != nil and me.role == "active") or
      Enum.any?(events, &(&1.type == "task_created" and &1.actor_id == viewer_id))
  end

  # Mirror of Coordination's reopen right: anyone ever in the
  # task — a circle_entry (024) is a join too.
  defp can_reopen?(events, viewer_id) do
    Enum.any?(
      events,
      &(&1.type in ["participation_joined", "circle_entry"] and
          &1.actor_id == viewer_id)
    )
  end

  # Open forms keep their candidate lists in step with the
  # journal: someone joining or a link appearing drops out.
  defp refresh_candidates(socket, scope) do
    socket =
      if socket.assigns.invite_form do
        assign(
          socket,
          :invite_candidates,
          Board.invite_candidates(scope, socket.assigns.task_id)
        )
      else
        socket
      end

    if socket.assigns.link_form do
      assign(socket, :link_candidates, Board.link_candidates(scope, socket.assigns.task_id))
    else
      socket
    end
  end

  # The wait is on a person only when someone from the task was
  # picked (follow-up 7a); a forged or stale id falls back to a
  # plain free-text wait.
  defp wait_attrs(what, ref, socket) when is_binary(ref) and ref != "" do
    if ref in socket.assigns.wait_targets do
      %{description: what, on: "person", ref: ref}
    else
      %{description: what}
    end
  end

  defp wait_attrs(what, _ref, _socket), do: %{description: what}

  defp retitle(socket, title) do
    if title == socket.assigns.tv.task.title do
      # refining nothing writes nothing — no noise event
      {:noreply, assign(socket, :title_form, false)}
    else
      run(socket, nil, fn scope, task, v ->
        Coordination.change_title(scope, task, v, title)
      end)
    end
  end

  # The four link phrases of the form, as {kind, direction} for
  # `Coordination.link_tasks/6` — direction is relative to this task.
  defp link_kind("hard_needs"), do: {"hard", "needs_other"}
  defp link_kind("hard_needed"), do: {"hard", "needed_by_other"}
  defp link_kind("soft_needs"), do: {"soft", "needs_other"}
  defp link_kind("soft_needed"), do: {"soft", "needed_by_other"}
  defp link_kind(_other), do: :error

  # LiveView upload errors as vocabulary phrases; anything beyond the
  # size limit falls back to the generic refusal.
  defp upload_failure(:too_large), do: error_message(:file_too_large)
  defp upload_failure(other), do: error_message(other)

  defp all_upload_errors(upload) do
    upload_errors(upload) ++ Enum.flat_map(upload.entries, &upload_errors(upload, &1))
  end

  # People a history row names beyond its actor: invitees and
  # redirect targets.
  defp mentioned_user_ids(events) do
    Enum.flat_map(events, fn e ->
      case e.type do
        "invited" -> [e.payload["invitee_id"]]
        "invite_redirected" -> [e.payload["to_user_id"]]
        _ -> []
      end
    end)
  end

  defp presence(nil), do: nil

  defp presence(text) do
    case String.trim(text) do
      "" -> nil
      text -> text
    end
  end
end
