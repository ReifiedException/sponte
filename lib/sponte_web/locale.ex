defmodule SponteWeb.Locale do
  @moduledoc """
  Puts the Gettext locale. The language belongs to the person, not the
  organization — it lives on `users.language` and travels with the
  account.

  Before authentication there is no setting yet, so the rule is simple
  (task 016): the browser's Accept-Language picks among uk/en/ru with
  `en` as the fallback. The plug memoizes the choice in the session so
  LiveViews mounted over the socket see the same locale the page was
  served with; after login the person's setting wins everywhere.
  """

  import Plug.Conn

  @supported ~w(uk en ru)
  @fallback "en"

  # -- Plug (the browser pipeline) -------------------------------------------

  def init(opts), do: opts

  def call(conn, _opts) do
    locale =
      case conn.assigns[:current_scope] do
        %{user: %{language: language}} when is_binary(language) ->
          language

        _ ->
          conn |> get_req_header("accept-language") |> preferred_locale()
      end

    Gettext.put_locale(SponteWeb.Gettext, locale)
    put_session(conn, :locale, locale)
  end

  # -- LiveView hook ---------------------------------------------------------

  def on_mount(:default, _params, session, socket) do
    locale =
      case socket.assigns[:current_scope] do
        %{user: %{language: language}} when is_binary(language) -> language
        _ -> session["locale"] || @fallback
      end

    Gettext.put_locale(SponteWeb.Gettext, locale)
    {:cont, socket}
  end

  # The header comes in preference order; the first supported language
  # wins ("uk-UA,ru;q=0.8" -> "uk").
  defp preferred_locale([]), do: @fallback

  defp preferred_locale([header | _rest]) do
    header
    |> String.split(",")
    |> Enum.map(fn entry ->
      entry
      |> String.split(";")
      |> hd()
      |> String.trim()
      |> String.downcase()
      |> String.split("-")
      |> hd()
    end)
    |> Enum.find(@fallback, &(&1 in @supported))
  end
end
