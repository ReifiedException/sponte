defmodule SponteWeb.TimeZone do
  @moduledoc """
  `on_mount` hook: the viewer's time zone into `socket.assigns.time_zone`
  (task 040). The browser sends its IANA zone as the `time_zone` connect
  param (`assets/js/app.js`); an unknown or missing name — and the first
  render, before the socket connects — falls back to the instance's
  zone. Lives in the assigns only: never in the database or the session.
  """

  import Phoenix.Component, only: [assign: 3]

  def on_mount(:default, _params, _session, socket) do
    client_zone =
      if Phoenix.LiveView.connected?(socket) do
        (Phoenix.LiveView.get_connect_params(socket) || %{})["time_zone"]
      end

    {:cont, assign(socket, :time_zone, Sponte.TimeZone.from_client(client_zone))}
  end

  @doc """
  The current moment in the viewer's zone. A LiveView mounted without
  this hook (outside its `live_session`) gets the instance zone — the
  same fallback as an unknown zone.
  """
  def now(%Phoenix.LiveView.Socket{assigns: assigns}) do
    Sponte.TimeZone.now(assigns[:time_zone] || Sponte.TimeZone.instance())
  end
end
