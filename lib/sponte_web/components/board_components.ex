defmodule SponteWeb.BoardComponents do
  @moduledoc """
  Shared pieces of the board and task screens: the toast. Markup and
  classes follow `design/board-prototype-v2.jsx`. The language switch
  moved to Settings (018) — work screens carry no settings chrome.
  """

  use SponteWeb, :html

  @doc "The bottom-center toast fed by flash; click dismisses it."
  attr :flash, :map, required: true

  def toast(assigns) do
    ~H"""
    <div
      :if={Phoenix.Flash.get(@flash, :info)}
      id="toast-info"
      class="sp-toast"
      phx-click="lv:clear-flash"
    >
      {Phoenix.Flash.get(@flash, :info)}
    </div>
    <div
      :if={Phoenix.Flash.get(@flash, :error)}
      id="toast-error"
      class="sp-toast"
      phx-click="lv:clear-flash"
    >
      {Phoenix.Flash.get(@flash, :error)}
    </div>
    """
  end
end
