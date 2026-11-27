defmodule SponteWeb.VersionController do
  @moduledoc """
  `GET /version` — the deploy-verification endpoint required by the
  policy (§3.5). Exactly three fields, all baked in at compile time:
  the endpoint must answer from constants, and its value must change
  with every build.
  """

  use SponteWeb, :controller

  defmodule Source do
    @moduledoc false
    # The build script (infra/deploy-remote.sh) exports GIT_SHA and
    # BUILT_AT; a dev/test compile falls back to asking git directly.
    def git_sha do
      System.get_env("GIT_SHA") || git_head() || "unknown"
    end

    defp git_head do
      case System.cmd("git", ["rev-parse", "HEAD"], stderr_to_stdout: true) do
        {out, 0} -> String.trim(out)
        _ -> nil
      end
    end
  end

  @version Mix.Project.config()[:version]
  @git_sha Source.git_sha()
  @built_at System.get_env("BUILT_AT") ||
              DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  # A cached beam compiled at an older commit would keep reporting that
  # commit — staleness reported as health. Recompile when the sha moves.
  def __mix_recompile__?, do: Source.git_sha() != @git_sha

  def show(conn, _params) do
    json(conn, %{version: @version, git_sha: @git_sha, built_at: @built_at})
  end
end
