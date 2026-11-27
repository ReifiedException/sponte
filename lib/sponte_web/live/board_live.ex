defmodule SponteWeb.BoardLive do
  @moduledoc """
  The personal board — four zones over `Sponte.Board.for_user/2`.
  Composition, vocabulary and behavior follow
  `design/board-prototype-v2.jsx`; everything computable comes ready
  from the reading layer, this module stays thin.

  A task where I declared a wait lives under "Waiting" only — a UI
  split, the data allows both. Completed tasks with my active
  participation stay under "Doing" (decision #2).

  Live updates: on the journal's "something new" signal the whole
  board is re-read. Deliberate MVP default.

  A task is born here too: the header form calls
  `Coordination.create_task/2` and lands the requester on the new task
  page — the observer join is part of the same append, so the task is
  already under "Watching".

  Circle invitations (022) get an indicator line, not a zone: a
  noticeable strip naming the caller (or counting the calls) that
  links to `/circles`. No accept buttons here — consent is given only
  through the dialog on the circles page, where the roster is visible.
  The "Asked to join" zone stays purely about tasks.
  """

  use SponteWeb, :live_view

  # Explicit refusal even if the live_session hooks are skipped
  # (EEF-CVE-2026-126334 workaround, task 036); the router hook stays.
  on_mount {SponteWeb.UserAuth, :require_authenticated}

  import SponteWeb.BoardComponents
  import SponteWeb.Vocabulary

  alias Sponte.Accounts
  alias Sponte.{Board, Circles, Coordination, Journal}

  @impl true
  def render(assigns) do
    ~H"""
    <div class="sponte">
      <main class="board">
        <header class="hdr">
          <div class="hdr-row">
            <h1>{gettext("My board")}</h1>
            <div class="hdr-side">
              <button type="button" class="sp-btn primary" phx-click="create-open">
                {gettext("New task…")}
              </button>
              <.link navigate={~p"/overview"} class="sp-btn ghost">
                {gettext("The whole picture")}
              </.link>
              <.link navigate={~p"/circles"} class="sp-btn ghost">
                {gettext("Circles")}
              </.link>
            </div>
          </div>
          <p class="sub">{subtitle(@now)}</p>
          <form :if={@create_form} class="waitform" phx-submit="create">
            <input
              type="text"
              name="title"
              placeholder={gettext("What needs to come out of it?")}
              autofocus
              required
            />
            <textarea
              name="description"
              placeholder={gettext("Details for the people who'll step in")}
            ></textarea>
            <button type="submit" class="sp-btn primary">{gettext("Create")}</button>
            <button type="button" class="sp-btn ghost" phx-click="create-cancel">
              {gettext("Cancel")}
            </button>
          </form>
        </header>

        <.link :if={@circle_calls != []} navigate={~p"/circles"} class="circle-call" id="circle-call">
          <%= case @circle_calls do %>
            <% [call] -> %>
              {gettext("%{name} asks you into a circle",
                name: name_of(@names, call.circle.holder_id)
              )}
            <% calls -> %>
              {ngettext(
                "You're asked into a circle",
                "You're asked into %{count} circles",
                length(calls)
              )}
          <% end %>
        </.link>

        <section class="zone" id="zone-doing">
          <h2>{gettext("Doing")}</h2>
          <p :if={@doing == []} class="hint">
            {gettext("You're not working in any task right now")}
          </p>
          <.link
            :for={entry <- @doing}
            navigate={~p"/tasks/#{entry.task.task_id}"}
            class={"sp-card " <> state_class(entry.picture.state)}
          >
            <span class="edge"></span>
            <span class="cardbody">
              <span class="title">{entry.task.title}</span>
              <span class="picture">{picture_line(entry.picture, @now)}</span>
              <span :if={entry.waited_on_by_me? and entry.task.open} class="sp-badge">
                {gettext("%{name} is waiting for you",
                  name: name_of(@names, hd(entry.waiting_on_me))
                )}
              </span>
            </span>
          </.link>
        </section>

        <section class="zone" id="zone-waiting">
          <h2>{gettext("Waiting")}</h2>
          <p :if={@board.waiting == []} class="hint">{gettext("No declared waits")}</p>
          <.link :for={w <- @board.waiting} navigate={~p"/tasks/#{w.task.task_id}"} class="waitrow">
            <span class="waitwhat">{w.waiting_on["description"]}</span>
            <span class="waitmeta">
              {gettext("%{title} · waiting for %{duration}",
                title: w.task.title,
                duration: duration(w.age_days)
              )}
            </span>
          </.link>
        </section>

        <section class="zone" id="zone-invited">
          <h2>{gettext("Asked to join")}</h2>
          <p :if={@board.invited == []} class="hint">{gettext("No new invitations")}</p>
          <div :for={inv <- @board.invited} class="invite" id={"invite-#{inv.invitation_id}"}>
            <p class="inv-from">
              {gettext("%{name} invites you into a task", name: name_of(@names, inv.invited_by))}
            </p>
            <p class="inv-title">{inv.task.title}</p>
            <p :if={inv.context} class="inv-ctx">{quoted(inv.context)}</p>
            <p :if={inv.requester_id} class="inv-cust">
              {gettext("Requester: %{name} — watching", name: name_of(@names, inv.requester_id))}
            </p>
            <div :if={@redirect_for != inv.invitation_id} class="btnrow">
              <button
                type="button"
                class="sp-btn primary"
                phx-click="accept"
                phx-value-invitation={inv.invitation_id}
              >
                {gettext("Step in")}
              </button>
              <button
                type="button"
                class="sp-btn"
                phx-click="decline"
                phx-value-invitation={inv.invitation_id}
              >
                {gettext("Decline")}
              </button>
              <button
                type="button"
                class="sp-btn"
                phx-click="redirect-open"
                phx-value-invitation={inv.invitation_id}
              >
                {gettext("Redirect")}
              </button>
            </div>
            <div :if={@redirect_for == inv.invitation_id} class="btnrow">
              <span class="redir-label">{gettext("To:")}</span>
              <button
                :for={candidate <- @candidates}
                type="button"
                class="sp-btn"
                phx-click="redirect"
                phx-value-invitation={inv.invitation_id}
                phx-value-to={candidate.id}
              >
                {display_name(candidate)}
              </button>
              <button type="button" class="sp-btn ghost" phx-click="redirect-cancel">
                {gettext("Cancel")}
              </button>
            </div>
          </div>
        </section>

        <section class="zone" id="zone-observing">
          <h2>{gettext("Watching")}</h2>
          <p :if={@board.observing == []} class="hint">{gettext("You're not watching anything")}</p>
          <.link
            :for={o <- @board.observing}
            navigate={~p"/tasks/#{o.task.task_id}"}
            class={"watchrow " <> state_class(o.picture.state)}
          >
            <span class={"dot " <> state_class(o.picture.state)}></span>
            <span class="wr-title">{o.task.title}</span>
            <span class="wr-pic">{picture_line(o.picture, @now)}</span>
          </.link>
        </section>

        <footer class="foot">
          {gettext("No statuses. Everything you see is derived from what people did.")}
        </footer>
      </main>
      <.toast flash={@flash} />
    </div>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Sponte.PubSub, Journal.pubsub_topic())
      # The circle indicator must appear and vanish live too.
      Phoenix.PubSub.subscribe(Sponte.PubSub, Circles.Journal.pubsub_topic())
    end

    {:ok,
     socket
     |> assign(:redirect_for, nil)
     |> assign(:candidates, [])
     |> assign(:create_form, false)
     |> load_board()}
  end

  @impl true
  def handle_info({:journal, :appended}, socket) do
    {:noreply, load_board(socket)}
  end

  def handle_info({:circles, :appended}, socket) do
    {:noreply, load_board(socket)}
  end

  @impl true
  def handle_event("create-open", _params, socket),
    do: {:noreply, assign(socket, :create_form, true)}

  def handle_event("create-cancel", _params, socket),
    do: {:noreply, assign(socket, :create_form, false)}

  def handle_event("create", %{"title" => title} = params, socket) do
    case String.trim(title) do
      "" ->
        {:noreply, socket}

      title ->
        attrs = %{title: title, description: presence(params["description"])}

        case Coordination.create_task(socket.assigns.current_scope, attrs) do
          {:ok, [created | _]} ->
            # The requester lands on the task they just described; the
            # observer join (001) already put it under "Watching".
            {:noreply, push_navigate(socket, to: ~p"/tasks/#{created.task_id}")}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, error_message(reason))}
        end
    end
  end

  def handle_event("accept", %{"invitation" => invitation_id}, socket) do
    on_invitation(socket, invitation_id, fn socket, inv ->
      case invitation_command(socket, inv, &Coordination.accept_invitation/3) do
        {:ok, _events} ->
          put_flash(socket, :info, gettext("You're in — the task is under Doing"))

        {:error, reason} ->
          put_flash(socket, :error, error_message(reason))
      end
    end)
  end

  def handle_event("decline", %{"invitation" => invitation_id}, socket) do
    on_invitation(socket, invitation_id, fn socket, inv ->
      inviter = name_of(socket.assigns.names, inv.invited_by)

      case invitation_command(socket, inv, &Coordination.decline_invitation/3) do
        {:ok, _events} ->
          put_flash(
            socket,
            :info,
            gettext("Invitation declined — %{name} will see that", name: inviter)
          )

        {:error, reason} ->
          put_flash(socket, :error, error_message(reason))
      end
    end)
  end

  def handle_event("redirect-open", %{"invitation" => invitation_id}, socket) do
    me = socket.assigns.current_scope.user
    candidates = Enum.reject(Accounts.list_users(), &(&1.id == me.id))

    {:noreply, assign(socket, redirect_for: invitation_id, candidates: candidates)}
  end

  def handle_event("redirect-cancel", _params, socket) do
    {:noreply, assign(socket, redirect_for: nil, candidates: [])}
  end

  def handle_event("redirect", %{"invitation" => invitation_id, "to" => to_user_id}, socket) do
    target = Enum.find(socket.assigns.candidates, &(&1.id == to_user_id))

    on_invitation(socket, invitation_id, fn socket, inv ->
      version = Journal.current_version(inv.task.task_id)
      scope = socket.assigns.current_scope

      case Coordination.redirect_invitation(scope, invitation_id, version, to_user_id) do
        {:ok, _events} ->
          put_flash(
            socket,
            :info,
            gettext("Invitation redirected to %{name}", name: display_name(target))
          )

        {:error, reason} ->
          put_flash(socket, :error, error_message(reason))
      end
    end)
  end

  # -- Internals -------------------------------------------------------------

  defp presence(nil), do: nil

  defp presence(text) do
    case String.trim(text) do
      "" -> nil
      text -> text
    end
  end

  # Runs an action on an invitation still present on the board; a stale
  # click (someone else answered meanwhile) gets a human flash instead
  # of a crash. The board is re-read either way.
  defp on_invitation(socket, invitation_id, fun) do
    socket =
      case Enum.find(socket.assigns.board.invited, &(&1.invitation_id == invitation_id)) do
        nil -> put_flash(socket, :error, error_message(:invitation_not_found))
        inv -> fun.(socket, inv)
      end

    {:noreply,
     socket
     |> assign(:redirect_for, nil)
     |> assign(:candidates, [])
     |> load_board()}
  end

  defp invitation_command(socket, inv, command) do
    version = Journal.current_version(inv.task.task_id)
    command.(socket.assigns.current_scope, inv.invitation_id, version)
  end

  defp load_board(socket) do
    # Dates on the page follow the viewer's calendar (task 040).
    now = SponteWeb.TimeZone.now(socket)
    board = Board.for_user(socket.assigns.current_scope, now)
    circle_calls = Circles.pending_invitations(socket.assigns.current_scope)

    # UI split per the prototype: a task where I wait lives under
    # "Waiting"; completed tasks with my active participation close the
    # "Doing" list.
    waiting_ids = MapSet.new(board.waiting, & &1.task.task_id)
    {done, open} = Enum.split_with(board.doing, &(not &1.task.open))
    doing = Enum.reject(open, &MapSet.member?(waiting_ids, &1.task.task_id)) ++ done

    name_ids =
      Enum.flat_map(board.doing, &Enum.take(&1.waiting_on_me, 1)) ++
        Enum.flat_map(board.invited, &[&1.invited_by, &1.requester_id]) ++
        Enum.map(circle_calls, & &1.circle.holder_id)

    socket
    |> assign(:page_title, gettext("My board"))
    |> assign(:now, now)
    |> assign(:board, board)
    |> assign(:doing, doing)
    |> assign(:circle_calls, circle_calls)
    |> assign(:names, Accounts.users_map(Enum.reject(name_ids, &is_nil/1)))
  end
end
