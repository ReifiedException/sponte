defmodule SponteWeb.CirclesLive do
  @moduledoc """
  The circles page (task 022): the invitations to me, the circles I
  hold and the circles I am in — everything over
  `Sponte.Circles.for_user/1`, this module stays thin.

  Accepting goes through the consent dialog and nowhere else: the
  dialog spells out the full grant — the lens over my presence and the
  reasoned entry into my tasks — although both arrive in later tasks.
  The consent is taken in full from day one, so switching the lens on
  later cannot devalue its informedness retroactively; the dialog says
  honestly that the mechanics come later.

  Live updates mirror the board: on the circles journal's "something
  new" signal the whole page is re-read.
  """

  use SponteWeb, :live_view

  # Explicit refusal even if the live_session hooks are skipped
  # (EEF-CVE-2026-126334 workaround, task 036); the router hook stays.
  on_mount {SponteWeb.UserAuth, :require_authenticated}

  import SponteWeb.BoardComponents
  import SponteWeb.Vocabulary

  alias Sponte.{Accounts, Circles}

  @impl true
  def render(assigns) do
    ~H"""
    <div class="sponte">
      <main class="board">
        <header class="hdr">
          <div class="hdr-row">
            <h1>{gettext("Circles")}</h1>
            <div class="hdr-side">
              <button type="button" class="sp-btn primary" phx-click="create-open">
                {gettext("New circle…")}
              </button>
              <.link navigate={~p"/"} class="sp-btn ghost">{gettext("My board")}</.link>
            </div>
          </div>
          <p class="sub">
            {gettext("A circle is who you let see how your work is going — always by consent.")}
          </p>
          <form :if={@create_form} class="waitform" phx-submit="create">
            <input
              type="text"
              name="name"
              placeholder={gettext("The circle's name")}
              autofocus
              required
            />
            <textarea
              name="description"
              placeholder={gettext("What this circle is for — people read this before agreeing")}
            ></textarea>
            <button type="submit" class="sp-btn primary">{gettext("Create")}</button>
            <button type="button" class="sp-btn ghost" phx-click="create-cancel">
              {gettext("Cancel")}
            </button>
          </form>
        </header>

        <section class="zone" id="zone-circle-invitations">
          <h2>{gettext("Asked into a circle")}</h2>
          <p :if={@page.invitations == []} class="hint">
            {gettext("No one is asking you into a circle")}
          </p>
          <div
            :for={inv <- @page.invitations}
            class="invite"
            id={"circle-invite-#{inv.invitation_id}"}
          >
            <p class="inv-from">
              {gettext("%{name} asks you into a circle",
                name: name_of(@names, inv.circle.holder_id)
              )}
            </p>
            <p class="inv-title">{inv.circle.name}</p>
            <p :if={inv.circle.description} class="inv-ctx">{quoted(inv.circle.description)}</p>
            <div :if={@consent_for != inv.invitation_id} class="btnrow">
              <button
                type="button"
                class="sp-btn primary"
                phx-click="consent-open"
                phx-value-invitation={inv.invitation_id}
              >
                {gettext("Enter the circle…")}
              </button>
              <button
                type="button"
                class="sp-btn"
                phx-click="decline"
                phx-value-invitation={inv.invitation_id}
              >
                {gettext("Decline")}
              </button>
            </div>
            <div :if={@consent_for == inv.invitation_id} class="consent" id="consent-dialog">
              <p class="consent-grant">
                {gettext(
                  "You allow %{name} to see what you're busy with — which tasks you are in and whether they are moving — and to enter your tasks, each time with a mandatory reason. Every such entry is visible to you and to everyone in the task. Leaving the circle stops this, but tasks already entered this way stay visible to %{name} for good.",
                  name: name_of(@names, inv.circle.holder_id)
                )}
              </p>
              <p class="consent-note">
                {gettext("Both work from the moment you agree.")}
              </p>
              <div class="btnrow">
                <button
                  type="button"
                  class="sp-btn primary"
                  phx-click="accept"
                  phx-value-invitation={inv.invitation_id}
                >
                  {gettext("Agree and enter the circle")}
                </button>
                <button type="button" class="sp-btn ghost" phx-click="consent-cancel">
                  {gettext("Cancel")}
                </button>
              </div>
            </div>
          </div>
        </section>

        <section class="zone" id="zone-circles-held">
          <h2>{gettext("Circles you hold")}</h2>
          <p :if={@page.held == []} class="hint">{gettext("You don't hold any circles")}</p>
          <div :for={entry <- @page.held} class="invite" id={"held-#{entry.circle.circle_id}"}>
            <p class="inv-title">
              <.link navigate={~p"/circles/#{entry.circle.circle_id}"}>{entry.circle.name}</.link>
            </p>
            <p :if={entry.circle.description} class="inv-ctx">{entry.circle.description}</p>
            <ul class="people">
              <li :for={m <- entry.memberships}>
                <span class="p-name">{name_of(@names, m.user_id)}</span>
                <span class="p-role">{circle_fate(m.state)}</span>
              </li>
            </ul>
            <div :if={@invite_for != entry.circle.circle_id} class="btnrow">
              <button
                type="button"
                class="sp-btn"
                phx-click="invite-open"
                phx-value-circle={entry.circle.circle_id}
              >
                {gettext("Invite…")}
              </button>
            </div>
            <div :if={@invite_for == entry.circle.circle_id} class="btnrow">
              <p :if={@candidates == []} class="hint">
                {gettext("No one to invite: everyone is already in or invited.")}
              </p>
              <button
                :for={candidate <- @candidates}
                type="button"
                class="sp-btn"
                phx-click="invite"
                phx-value-circle={entry.circle.circle_id}
                phx-value-to={candidate.id}
              >
                {display_name(candidate)}
              </button>
              <button type="button" class="sp-btn ghost" phx-click="invite-cancel">
                {gettext("Cancel")}
              </button>
            </div>
          </div>
        </section>

        <section class="zone" id="zone-circles-in">
          <h2>{gettext("Circles you're in")}</h2>
          <p :if={@page.member_of == []} class="hint">{gettext("You're not in any circle")}</p>
          <div :for={entry <- @page.member_of} class="invite" id={"in-#{entry.circle.circle_id}"}>
            <p class="inv-title">
              <.link navigate={~p"/circles/#{entry.circle.circle_id}"}>{entry.circle.name}</.link>
            </p>
            <p class="inv-from">
              {gettext("Held by %{name}", name: name_of(@names, entry.circle.holder_id))}
            </p>
            <p :if={entry.circle.description} class="inv-ctx">{entry.circle.description}</p>
            <ul class="people">
              <li :for={m <- entry.memberships}>
                <span class="p-name">{name_of(@names, m.user_id)}</span>
                <span class="p-role">{circle_fate(m.state)}</span>
              </li>
            </ul>
            <div class="btnrow">
              <button
                type="button"
                class="sp-btn"
                phx-click="leave"
                phx-value-circle={entry.circle.circle_id}
              >
                {gettext("Leave the circle")}
              </button>
            </div>
          </div>
        </section>

        <footer class="foot">
          {gettext(
            "Being in a circle changes nothing in your tasks — it only lets the holder see how you're doing."
          )}
        </footer>
      </main>
      <.toast flash={@flash} />
    </div>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Sponte.PubSub, Circles.Journal.pubsub_topic())
    end

    {:ok,
     socket
     |> assign(create_form: false, consent_for: nil, invite_for: nil, candidates: [])
     |> load_page()}
  end

  @impl true
  def handle_info({:circles, :appended}, socket) do
    {:noreply, load_page(socket)}
  end

  @impl true
  def handle_event("create-open", _params, socket),
    do: {:noreply, assign(socket, :create_form, true)}

  def handle_event("create-cancel", _params, socket),
    do: {:noreply, assign(socket, :create_form, false)}

  def handle_event("create", %{"name" => name} = params, socket) do
    case String.trim(name) do
      "" ->
        {:noreply, socket}

      name ->
        attrs = %{name: name, description: presence(params["description"])}

        case Circles.create_circle(socket.assigns.current_scope, attrs) do
          {:ok, _event} ->
            {:noreply, socket |> assign(:create_form, false) |> load_page()}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, circle_error_message(reason))}
        end
    end
  end

  def handle_event("consent-open", %{"invitation" => invitation_id}, socket),
    do: {:noreply, assign(socket, :consent_for, invitation_id)}

  def handle_event("consent-cancel", _params, socket),
    do: {:noreply, assign(socket, :consent_for, nil)}

  def handle_event("accept", %{"invitation" => invitation_id}, socket) do
    on_invitation(socket, invitation_id, fn socket, inv ->
      case invitation_command(socket, inv, &Circles.accept_invitation/3) do
        {:ok, _event} ->
          put_flash(socket, :info, gettext("You're in the circle now"))

        {:error, reason} ->
          put_flash(socket, :error, circle_error_message(reason))
      end
    end)
  end

  def handle_event("decline", %{"invitation" => invitation_id}, socket) do
    on_invitation(socket, invitation_id, fn socket, inv ->
      holder = name_of(socket.assigns.names, inv.circle.holder_id)

      case invitation_command(socket, inv, &Circles.decline_invitation/3) do
        {:ok, _event} ->
          put_flash(
            socket,
            :info,
            gettext("Invitation declined — %{name} will see that", name: holder)
          )

        {:error, reason} ->
          put_flash(socket, :error, circle_error_message(reason))
      end
    end)
  end

  def handle_event("invite-open", %{"circle" => circle_id}, socket) do
    candidates = Circles.invite_candidates(socket.assigns.current_scope, circle_id)
    {:noreply, assign(socket, invite_for: circle_id, candidates: candidates)}
  end

  def handle_event("invite-cancel", _params, socket) do
    {:noreply, assign(socket, invite_for: nil, candidates: [])}
  end

  def handle_event("invite", %{"circle" => circle_id, "to" => to_user_id}, socket) do
    version = Circles.Journal.current_version(circle_id)

    socket =
      case Circles.invite(socket.assigns.current_scope, circle_id, version, to_user_id) do
        # No toast: the confirmation is the new roster row.
        {:ok, _event} -> socket
        {:error, reason} -> put_flash(socket, :error, circle_error_message(reason))
      end

    {:noreply, socket |> assign(invite_for: nil, candidates: []) |> load_page()}
  end

  def handle_event("leave", %{"circle" => circle_id}, socket) do
    version = Circles.Journal.current_version(circle_id)

    socket =
      case Circles.leave(socket.assigns.current_scope, circle_id, version) do
        {:ok, _event} ->
          put_flash(socket, :info, gettext("You left the circle — the holder will see that"))

        {:error, reason} ->
          put_flash(socket, :error, circle_error_message(reason))
      end

    {:noreply, load_page(socket)}
  end

  # -- Internals -------------------------------------------------------------

  defp presence(nil), do: nil

  defp presence(text) do
    case String.trim(text) do
      "" -> nil
      text -> text
    end
  end

  # Runs an action on an invitation still on the page; a stale click
  # (already answered in another tab) gets a human flash, not a crash.
  defp on_invitation(socket, invitation_id, fun) do
    socket =
      case Enum.find(socket.assigns.page.invitations, &(&1.invitation_id == invitation_id)) do
        nil -> put_flash(socket, :error, circle_error_message(:invitation_not_found))
        inv -> fun.(socket, inv)
      end

    {:noreply, socket |> assign(:consent_for, nil) |> load_page()}
  end

  defp invitation_command(socket, inv, command) do
    version = Circles.Journal.current_version(inv.circle.circle_id)
    command.(socket.assigns.current_scope, inv.invitation_id, version)
  end

  defp load_page(socket) do
    page = Circles.for_user(socket.assigns.current_scope)

    name_ids =
      Enum.map(page.invitations, & &1.circle.holder_id) ++
        Enum.flat_map(page.held ++ page.member_of, fn entry ->
          [entry.circle.holder_id | Enum.map(entry.memberships, & &1.user_id)]
        end)

    socket
    |> assign(:page_title, gettext("Circles"))
    |> assign(:page, page)
    |> assign(:names, Accounts.users_map(name_ids))
  end
end
