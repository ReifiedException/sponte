defmodule SponteWeb.ContentSecurityPolicyTest do
  @moduledoc """
  The Content-Security-Policy of the `:browser` pipeline (task 031).

  These tests check the header and that every inline script the pages
  render is allowed by its sha256 hash. They cannot see what a browser
  blocks at run time (styles injected by JS, WebSocket, fonts): that
  needs the manual pass with the browser console open.
  """
  use SponteWeb.ConnCase, async: true

  @inline_script ~r{<script\b([^>]*)>(.*?)</script>}s

  defp csp(conn) do
    case get_resp_header(conn, "content-security-policy") do
      [policy] -> policy
      other -> flunk("expected one content-security-policy header, got #{inspect(other)}")
    end
  end

  defp directives(policy) do
    for part <- String.split(policy, ";", trim: true),
        [name | sources] = String.split(part),
        into: %{},
        do: {name, sources}
  end

  # Inline scripts are <script> tags without src; their allowed source is
  # 'sha256-<base64 of the exact bytes between the tags>'.
  defp inline_script_hashes(html) do
    for [_, attrs, body] <- Regex.scan(@inline_script, html),
        not String.contains?(attrs, "src=") do
      "'sha256-" <> Base.encode64(:crypto.hash(:sha256, body)) <> "'"
    end
  end

  defp assert_policy(conn) do
    policy = csp(conn)
    d = directives(policy)

    refute policy =~ "unsafe-inline"
    refute policy =~ "unsafe-eval"

    assert d["default-src"] == ["'self'"]
    assert d["object-src"] == ["'none'"]
    assert d["base-uri"] == ["'self'"]
    assert d["form-action"] == ["'self'"]
    assert d["frame-ancestors"] == ["'none'"]
    assert d["connect-src"] == ["'self'"]
    assert d["img-src"] == ["'self'", "data:"]
    # Fonts are served from priv/static/fonts (task 037): no external
    # stylesheet or font host.
    assert d["style-src"] == ["'self'"]
    assert d["font-src"] == ["'self'"]

    hashes = inline_script_hashes(html_response(conn, 200))
    assert hashes != [], "expected the inline theme script in the root layout"

    for hash <- hashes do
      assert hash in d["script-src"],
             "inline script #{hash} is not allowed by script-src #{inspect(d["script-src"])}; " <>
               "update the hash in SponteWeb.Router @browser_headers"
    end

    # Only 'self' and the hashes of scripts actually rendered: a stale
    # hash left behind after editing the script fails here too.
    assert Enum.sort(d["script-src"]) == Enum.sort(["'self'" | Enum.uniq(hashes)])
  end

  test "public page carries the policy and allows its inline script", %{conn: conn} do
    assert_policy(get(conn, ~p"/users/log-in"))
  end

  test "registration page carries the same policy", %{conn: conn} do
    assert_policy(get(conn, ~p"/users/register"))
  end

  describe "logged in" do
    setup :register_and_log_in_user

    test "protected page carries the policy and allows its inline script", %{conn: conn} do
      assert_policy(get(conn, ~p"/"))
    end

    test "settings page carries the same policy", %{conn: conn} do
      assert_policy(get(conn, ~p"/users/settings"))
    end

    # The dev tools (/dev/*) have their own, weaker policy with
    # 'unsafe-inline'; it must never reach a :browser page.
    test "no browser page allows unsafe-inline or unsafe-eval", %{conn: conn} do
      paths =
        for %{verb: :get, path: path} <- SponteWeb.Router.__routes__(),
            not String.contains?(path, ":"),
            path != "/version",
            not String.starts_with?(path, "/dev/"),
            do: path

      assert "/" in paths and "/overview/graph" in paths

      for path <- paths do
        policy = conn |> get(path) |> csp()
        refute policy =~ "unsafe-", "#{path}: #{policy}"
      end
    end
  end

  test "the JSON /version endpoint is outside the browser pipeline", %{conn: conn} do
    conn = get(conn, ~p"/version")
    assert get_resp_header(conn, "content-security-policy") == []
  end
end
