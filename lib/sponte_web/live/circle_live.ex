defmodule SponteWeb.CircleLive do
  @moduledoc """
  One circle: name, description, who holds it and the full roster with
  the fates of its invitations — what every involved person sees,
  holder and members alike (the circle of visibility is always
  visible, turned on itself).

  Visibility mirrors `/tasks/:id` (task 020): `Circles.circle_view/2`
  returns `nil` for a circle the viewer is not involved in, and the
  mount answers exactly as it does for a missing id — the same
  redirect, no "no access" that would confirm existence. Actions live
  on the circles page; this page is the circle's face.

  For the holder — and only for the holder — the page carries the lens
  section (task 023) under the roster: each member's active open
  tasks, ordinary rows where the holder is involved and anonymous ones
  where not. An anonymous row renders no title, no names, no wait
  texts and **no task id anywhere in the DOM** — the id's absence is
  what keeps rows unlinkable across members even to a page inspector.
  Members are ordered neutrally by name; no aggregates and no
  comparisons between people.

  The anonymous row is the single point of the reasoned entry (024):
  its button opens the warning dialog — the genre and tone of the 022
  consent dialog, identical for every task (uniformity, org-lens.md:
  the warning must carry no information about what is behind the
  door). The DOM names the target by an opaque per-render ref
  (`Lens.with_entry_refs/3`); the task id side stays on the server.
  Confirming lands on the task page — the title opens by the act, not
  by the screen.
  """

  use SponteWeb, :live_view

  # Explicit refusal even if the live_session hooks are skipped
  # (EEF-CVE-2026-126334 workaround, task 036); the router hook stays.
  on_mount {SponteWeb.UserAuth, :require_authenticated}

  import SponteWeb.Vocabulary

  alias Sponte.{Accounts, Circles, Coordination, Journal}
  alias Sponte.Circles.Lens

  @impl true
  def render(assigns) do
    ~H"""
    <div class="sponte">
      <main class="taskview">
        <div class="hdr-row">
          <.link navigate={~p"/circles"} class="back">{gettext("← Circles")}</.link>
        </div>

        <div class="tv-head">
          <h1>{@view.circle.name}</h1>
          <p class="tv-picture">
            <%= if @view.circle.holder_id == @current_scope.user.id do %>
              {gettext("You hold this circle")}
            <% else %>
              {gettext("Held by %{name}", name: name_of(@names, @view.circle.holder_id))}
            <% end %>
          </p>
          <p :if={@view.circle.description} class="tv-desc">{@view.circle.description}</p>
        </div>

        <section class="tv-block">
          <h3>{gettext("Who is in the circle")}</h3>
          <ul class="people">
            <li>
              <span class="p-name">{name_of(@names, @view.circle.holder_id)}</span>
              <span class="p-role">{gettext("holds the circle")}</span>
            </li>
            <li :for={m <- @view.memberships}>
              <span class="p-name">{name_of(@names, m.user_id)}</span>
              <span class="p-role">{circle_fate(m.state)}</span>
            </li>
          </ul>
        </section>

        <section :if={@lens} class="tv-block" id="lens">
          <h3>{gettext("What the circle is busy with")}</h3>
          <div :for={member <- @lens.members} class="lens-member">
            <p class="lens-name">
              <span class="p-name">{name_of(@names, member.user_id)}</span>
              <span :if={member.entries != []} class="p-role">
                {lens_count(length(member.entries))}
              </span>
              <span :if={member.entries == []} class="p-role">{lens_empty_line()}</span>
            </p>
            <%= for entry <- member.entries do %>
              <%= case entry do %>
                <% %{kind: :task} = entry -> %>
                  <.link
                    navigate={~p"/tasks/#{entry.task.task_id}"}
                    class={"watchrow " <> state_class(entry.picture.state)}
                  >
                    <span class={"dot " <> state_class(entry.picture.state)}></span>
                    <span class="wr-title">{entry.task.title}</span>
                    <span class="wr-pic">{picture_line(entry.picture, @now)}</span>
                  </.link>
                <% entry -> %>
                  <p class="lens-anon">
                    <span class={"dot " <> state_class(entry.state)}></span>
                    <span class="wr-pic">{lens_anonymous_line(entry, @now)}</span>
                    <button
                      :if={@entry_for != entry.ref}
                      type="button"
                      class="sp-btn ghost"
                      phx-click="entry-open"
                      phx-value-ref={entry.ref}
                    >
                      {gettext("Open to yourself…")}
                    </button>
                  </p>
                  <div :if={@entry_for == entry.ref} class="consent" id="entry-dialog">
                    <p class="consent-grant">
                      {gettext(
                        "You are opening to yourself a task you're not in — by right of your circle."
                      )}
                    </p>
                    <p class="consent-grant">
                      {gettext(
                        "The title and content will become visible to you — for good. The act will appear in the task's history with your reason, visible to everyone involved. You will become a watcher; working in the task is a separate step."
                      )}
                    </p>
                    <form class="waitform" phx-submit="entry">
                      <input type="hidden" name="ref" value={entry.ref} />
                      <textarea
                        name="reason"
                        placeholder={
                          gettext("Why are you opening it? Everyone involved will read this")
                        }
                        autofocus
                        required
                      ></textarea>
                      <button type="submit" class="sp-btn primary">
                        {gettext("Open to yourself")}
                      </button>
                      <button type="button" class="sp-btn ghost" phx-click="entry-cancel">
                        {gettext("Cancel")}
                      </button>
                    </form>
                  </div>
              <% end %>
            <% end %>
          </div>
        </section>
      </main>
    </div>
    """
  end

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    socket = assign(socket, entry_for: nil, entry_refs: %{})

    with {:ok, circle_id} <- Ecto.UUID.cast(id),
         %{} = socket <- load_circle(assign(socket, :circle_id, circle_id)) do
      if connected?(socket) do
        Phoenix.PubSub.subscribe(Sponte.PubSub, Circles.Journal.pubsub_topic())
        # The lens rows follow task activity, not only circle events.
        Phoenix.PubSub.subscribe(Sponte.PubSub, Sponte.Journal.pubsub_topic())
      end

      {:ok, socket}
    else
      _ -> {:ok, push_navigate(socket, to: ~p"/circles")}
    end
  end

  @impl true
  def handle_info({:circles, :appended}, socket) do
    case load_circle(socket) do
      %{} = socket -> {:noreply, socket}
      nil -> {:noreply, push_navigate(socket, to: ~p"/circles")}
    end
  end

  def handle_info({:journal, :appended}, socket) do
    case load_circle(socket) do
      %{} = socket -> {:noreply, socket}
      nil -> {:noreply, push_navigate(socket, to: ~p"/circles")}
    end
  end

  @impl true
  def handle_event("entry-open", %{"ref" => ref}, socket),
    do: {:noreply, assign(socket, :entry_for, ref)}

  def handle_event("entry-cancel", _params, socket),
    do: {:noreply, assign(socket, :entry_for, nil)}

  def handle_event("entry", %{"ref" => ref, "reason" => reason}, socket) do
    case socket.assigns.entry_refs[ref] do
      nil ->
        # The lens moved under the click (a live reload regenerated the
        # refs) — a human flash and a fresh read, never a crash.
        {:noreply,
         socket
         |> put_flash(:error, circle_error_message(:version_conflict))
         |> reload_after_entry()}

      task_id ->
        version = Journal.current_version(task_id)

        case Coordination.enter_by_circle(socket.assigns.current_scope, task_id, version, reason) do
          {:ok, _events} ->
            # The title opens by the act: straight to the task page.
            {:noreply, push_navigate(socket, to: ~p"/tasks/#{task_id}")}

          {:error, reason} ->
            {:noreply,
             socket
             |> put_flash(:error, circle_error_message(reason))
             |> reload_after_entry()}
        end
    end
  end

  defp reload_after_entry(socket) do
    socket = assign(socket, :entry_for, nil)

    case load_circle(socket) do
      %{} = socket -> socket
      nil -> push_navigate(socket, to: ~p"/circles")
    end
  end

  defp load_circle(socket) do
    scope = socket.assigns.current_scope
    # Dates on the page follow the viewer's calendar (task 040).
    now = SponteWeb.TimeZone.now(socket)

    case Circles.circle_view(scope, socket.assigns.circle_id) do
      nil ->
        nil

      view ->
        name_ids = [view.circle.holder_id | Enum.map(view.memberships, & &1.user_id)]
        names = Accounts.users_map(name_ids)

        {lens, entry_refs} =
          case Lens.with_entry_refs(scope, socket.assigns.circle_id, now) do
            nil -> {nil, %{}}
            {lens, refs} -> {sort_members(lens, names), refs}
          end

        socket
        |> assign(:page_title, view.circle.name)
        |> assign(:view, view)
        |> assign(:now, now)
        |> assign(:names, names)
        |> assign(:lens, lens)
        |> assign(:entry_refs, entry_refs)
    end
  end

  # Neutral member order — by visible name, nothing else.
  defp sort_members(lens, names) do
    %{lens | members: Enum.sort_by(lens.members, &name_of(names, &1.user_id))}
  end
end
