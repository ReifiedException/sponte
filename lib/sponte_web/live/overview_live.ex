defmodule SponteWeb.OverviewLive do
  @moduledoc """
  The team view (tasks 010–011): every task the viewer sees, either as
  a list of state groups or as a graph of links, over
  `Sponte.Board.overview/2` and `Board.overview_links/1`. No columns,
  no dragging — a pure projection. Since task 020 the view is the
  viewer's personal subgraph: visibility derives from involvement
  (docs/visibility.md), and a link across its boundary shows as a
  stub without a title.

  The graph draws tasks and links only — never people. Geometry comes
  precomputed from `SponteWeb.OverviewGraph` (server-side and
  deterministic), so the template just places SVG shapes.

  Live updates mirror the board (003): the journal's "something new"
  signal re-reads the whole view.
  """

  use SponteWeb, :live_view

  # Explicit refusal even if the live_session hooks are skipped
  # (EEF-CVE-2026-126334 workaround, task 036); the router hook stays.
  on_mount {SponteWeb.UserAuth, :require_authenticated}

  import SponteWeb.Vocabulary

  alias Sponte.{Board, Journal}
  alias SponteWeb.OverviewGraph

  @impl true
  def render(assigns) do
    ~H"""
    <div class="sponte">
      <main class="board">
        <header class="hdr">
          <div class="hdr-row">
            <h1>{gettext("The whole picture")}</h1>
            <div class="hdr-side">
              <.link
                patch={~p"/overview"}
                class={"sp-btn " <> if(@live_action == :list, do: "primary", else: "ghost")}
              >
                {gettext("List")}
              </.link>
              <.link
                patch={~p"/overview/graph"}
                class={"sp-btn " <> if(@live_action == :graph, do: "primary", else: "ghost")}
              >
                {gettext("Graph")}
              </.link>
              <.link navigate={~p"/"} class="sp-btn ghost">{gettext("My board")}</.link>
            </div>
          </div>
          <p class="sub">{subtitle(@now)}</p>
        </header>

        <p :if={@groups == []} class="hint">{gettext("No tasks yet")}</p>

        <%= if @live_action == :graph do %>
          <section :if={@graph.nodes != []} class="zone" id="graph-linked">
            <svg
              viewBox={"0 0 #{@graph.width} #{@graph.height}"}
              width={@graph.width}
              height={@graph.height}
              class="graph"
              role="img"
            >
              <defs>
                <marker id="arrow" markerWidth="8" markerHeight="8" refX="7" refY="4" orient="auto">
                  <path d="M0,0 L8,4 L0,8 z" />
                </marker>
                <marker
                  id="arrow-soft"
                  markerWidth="9"
                  markerHeight="9"
                  refX="7"
                  refY="4.5"
                  orient="auto"
                >
                  <path class="soft-tip" d="M0.5,0.5 L7.5,4.5 L0.5,8.5 z" />
                </marker>
              </defs>
              <line
                :for={edge <- @graph.edges}
                class={"gedge #{edge.kind}"}
                x1={edge.x1}
                y1={edge.y1}
                x2={edge.x2}
                y2={edge.y2}
                marker-end={"url(##{if edge.kind == :hard, do: "arrow", else: "arrow-soft"})"}
              />
              <.graph_node :for={node <- @graph.nodes} node={node} />
            </svg>
            <p class="glegend">{gettext("Solid arrow: can't finish before the task it points at")}</p>
            <p class="glegend">
              {gettext("Dashed arrow: points at the task whose result this one uses")}
            </p>
          </section>

          <section :if={@graph.unlinked.nodes != []} class="zone" id="graph-unlinked">
            <h2>{gettext("Not linked yet")}</h2>
            <svg
              viewBox={"0 0 #{@graph.unlinked.width} #{@graph.unlinked.height}"}
              width={@graph.unlinked.width}
              height={@graph.unlinked.height}
              class="graph"
              role="img"
            >
              <.graph_node :for={node <- @graph.unlinked.nodes} node={node} />
            </svg>
          </section>
        <% else %>
          <section :for={{state, entries} <- @groups} class="zone" id={"group-#{state}"}>
            <h2>{group_heading(state)}</h2>
            <.link
              :for={entry <- entries}
              navigate={~p"/tasks/#{entry.task.task_id}"}
              class={"sp-card " <> state_class(entry.picture.state)}
            >
              <span class="edge"></span>
              <span class="cardbody">
                <span class="title">{entry.task.title}</span>
                <span class="picture">{picture_line(entry.picture, @now)}</span>
                <span :for={w <- entry.picture.waits} :if={state == :waiting} class="waitmeta">
                  {w.description} · {duration(Sponte.TimeZone.calendar_days(w.since, @now))}
                </span>
              </span>
            </.link>
          </section>
        <% end %>

        <footer class="foot">
          {gettext("No statuses. Everything you see is derived from what people did.")}
        </footer>
      </main>
    </div>
    """
  end

  # One task node: a click goes to the task page, the full title lives
  # in the native tooltip. A hidden node — the invisible end of a link
  # across the visibility boundary — is a fact without a title: no
  # name, no click, no tooltip.
  defp graph_node(%{node: %{state: :hidden}} = assigns) do
    ~H"""
    <g>
      <rect
        class="gnode outside"
        x={@node.x}
        y={@node.y}
        width={OverviewGraph.node_w()}
        height={OverviewGraph.node_h()}
        rx="7"
      />
      <text class="glabel outside" x={@node.x + 12} y={@node.y + 23}>
        {gettext("outside your circle")}
      </text>
    </g>
    """
  end

  defp graph_node(assigns) do
    ~H"""
    <.link navigate={~p"/tasks/#{@node.id}"}>
      <rect
        class={"gnode " <> state_class(@node.state)}
        x={@node.x}
        y={@node.y}
        width={OverviewGraph.node_w()}
        height={OverviewGraph.node_h()}
        rx="7"
      />
      <text class="glabel" x={@node.x + 12} y={@node.y + 23}>{@node.title}</text>
      <title>{@node.full_title}</title>
    </.link>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Sponte.PubSub, Journal.pubsub_topic())
    end

    {:ok, load_overview(socket)}
  end

  @impl true
  def handle_params(_params, _uri, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_info({:journal, :appended}, socket) do
    {:noreply, load_overview(socket)}
  end

  # The group headings are vocabulary, not translations of state names.
  defp group_heading(:waiting), do: gettext("Stalled")
  defp group_heading(:cooling), do: gettext("Cooling down")
  defp group_heading(:cold), do: gettext("Gone cold")
  defp group_heading(:moving), do: gettext("Moving")
  defp group_heading(:completed), do: gettext("Completed")

  defp load_overview(socket) do
    # Dates on the page follow the viewer's calendar (task 040).
    now = SponteWeb.TimeZone.now(socket)
    scope = socket.assigns.current_scope
    groups = Board.overview(scope, now)
    entries = Enum.flat_map(groups, fn {_state, entries} -> entries end)

    socket
    |> assign(:page_title, gettext("The whole picture"))
    |> assign(:now, now)
    |> assign(:groups, groups)
    |> assign(:graph, OverviewGraph.build(entries, Board.overview_links(scope)))
  end
end
