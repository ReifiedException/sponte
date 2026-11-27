defmodule SponteWeb.VersionControllerTest do
  use SponteWeb.ConnCase, async: true

  test "GET /version: ровно три поля, sha из ожидаемого источника", %{conn: conn} do
    conn = get(conn, ~p"/version")
    body = json_response(conn, 200)

    assert Enum.sort(Map.keys(body)) == ["built_at", "git_sha", "version"]
    assert body["version"] == Mix.Project.config()[:version]

    expected_sha =
      System.get_env("GIT_SHA") ||
        with {out, 0} <- System.cmd("git", ["rev-parse", "HEAD"]), do: String.trim(out)

    assert body["git_sha"] == expected_sha
    assert {:ok, _, _} = DateTime.from_iso8601(body["built_at"])

    # the :api pipeline: polling this endpoint must not mint cookies
    assert get_resp_header(conn, "set-cookie") == []
  end
end
