defmodule Sponte.MixProject do
  use Mix.Project

  def project do
    [
      app: :sponte,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      dialyzer: [
        plt_local_path: "priv/plts",
        plt_core_path: "priv/plts",
        plt_add_apps: [:mix, :ex_unit]
      ],
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Sponte.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  def cli do
    [
      preferred_envs: [precommit: :test]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:bcrypt_elixir, "~> 3.0"},
      {:phoenix, "~> 1.8.9"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.2.0"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:sobelow, "~> 0.13", only: [:dev, :test], runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      {:phoenix_live_dashboard, "~> 0.8.3"},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.5", runtime: Mix.env() == :dev},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.2.0",
       sparse: "optimized",
       app: false,
       compile: false,
       depth: 1},
      {:daisyui,
       github: "saadeghi/daisyui",
       tag: "v5.5.20",
       sparse: "packages/bundle",
       app: false,
       compile: false,
       depth: 1},
      {:swoosh, "~> 1.16"},
      {:gen_smtp, "~> 1.2"},
      {:req, "~> 0.5"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:gettext, "~> 1.0"},
      {:jason, "~> 1.2"},
      {:dns_cluster, "~> 0.2.0"},
      {:bandit, "~> 1.5"},
      {:uuidv7, "~> 1.0"},
      {:oban, "~> 2.19"},
      {:tz, "~> 0.28"}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.setup", "assets.setup", "assets.build"],
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": ["compile", "tailwind sponte", "esbuild sponte"],
      "assets.deploy": [
        # compile first: Tailwind reads the colocated CSS that the
        # LiveView compiler emits into _build
        "compile",
        "tailwind sponte --minify",
        "esbuild sponte --minify",
        "phx.digest"
      ],
      "runtime.check": &check_runtime/1,
      "exceptions.check": &check_exceptions/1,
      "hex.audit.strict": &strict_hex_audit/1,
      # Network-heavy (~25 s); infra/deploy.sh runs it before pushing to
      # the server instead of every precommit (task 029).
      "deploy.audit": &strict_deps_audit/1,
      precommit: [
        "runtime.check",
        "compile --warnings-as-errors",
        "exceptions.check",
        "sobelow --config",
        "credo --strict",
        "dialyzer --list-unused-filters",
        "hex.audit.strict",
        "deps.unlock --unused",
        "format",
        "test"
      ]
    ]
  end

  # The running Elixir and OTP must be the ones pinned in .tool-versions:
  # gates that passed on another runtime prove nothing (task 029, §8).
  defp check_runtime(_args) do
    pins =
      for line <- File.read!(".tool-versions") |> String.split("\n", trim: true),
          [tool, version | _] = String.split(line),
          into: %{},
          do: {tool, version}

    expected_elixir = pins |> Map.fetch!("elixir") |> String.split("-otp-") |> hd()
    expected_otp = Map.fetch!(pins, "erlang")
    actual_elixir = System.version()
    actual_otp = otp_version()

    if {actual_elixir, actual_otp} != {expected_elixir, expected_otp} do
      Mix.raise(
        "runtime.check: expected Elixir #{expected_elixir} / OTP #{expected_otp} " <>
          "(.tool-versions), got Elixir #{actual_elixir} / OTP #{actual_otp}"
      )
    end

    Mix.shell().info("runtime.check: Elixir #{actual_elixir} / OTP #{actual_otp}")
  end

  defp otp_version do
    release = System.otp_release()

    [:code.root_dir(), "releases", release, "OTP_VERSION"]
    |> Path.join()
    |> File.read()
    |> case do
      {:ok, version} -> String.trim(version)
      {:error, _} -> release
    end
  end

  @review_by ~r/Review\sby:\s*(\S+)/
  @skip_comment ~r/#\s*sobelow_skip\s*\[/

  # Keeps exceptions targeted and temporary (tasks 028, 029):
  # - `skip: true` in .sobelow-conf would also honor a .sobelow-skips
  #   fingerprint file (`--mark-skip-all`), so its presence fails;
  # - every `# sobelow_skip` needs a review date in the comment block
  #   right above it (module attributes such as `@impl true` may sit in
  #   between);
  # - no review date in lib/, config/, mix.exs or .dialyzer_ignore.exs
  #   may be in the past, and an unparsable one fails too.
  # Lives here, not in lib/, so it never reaches the release.
  defp check_exceptions(_args) do
    if File.exists?(".sobelow-skips") do
      Mix.raise("exceptions.check: .sobelow-skips exists; use targeted # sobelow_skip only")
    end

    today = Date.utc_today()
    files = Path.wildcard("{lib,config}/**/*.{ex,exs,heex}")
    dated = files ++ Enum.filter(["mix.exs", ".dialyzer_ignore.exs"], &File.exists?/1)

    problems =
      Enum.flat_map(files, &undated_skips/1) ++
        for path <- dated,
            {line, no} <- numbered_lines(path),
            [_, raw] <- Regex.scan(@review_by, line),
            problem <- [review_date_problem(raw, today)],
            problem,
            do: "#{path}:#{no}: #{problem}"

    if problems != [] do
      Mix.raise(
        "exceptions.check: exceptions without a valid review date\n" <> Enum.join(problems, "\n")
      )
    end

    Mix.shell().info("exceptions.check: ok")
  end

  defp numbered_lines(path), do: path |> File.read!() |> String.split("\n") |> Enum.with_index(1)

  defp undated_skips(path) do
    lines = numbered_lines(path)
    by_no = Map.new(lines, fn {line, no} -> {no, line} end)

    for {line, no} <- lines,
        Regex.match?(@skip_comment, line),
        not Enum.any?(block_above(by_no, no), &Regex.match?(@review_by, &1)),
        do: "#{path}:#{no}: # sobelow_skip without a review date in its comment block"
  end

  # The skip line and the contiguous comment / module-attribute lines
  # above it.
  defp block_above(by_no, no) do
    no
    |> Stream.iterate(&(&1 - 1))
    |> Stream.map(&Map.get(by_no, &1))
    |> Enum.take_while(&(&1 != nil and String.trim_leading(&1) =~ ~r/^[#@]/))
  end

  # An audit against a stale cache must fail the gate, not pass it.
  # Hex 2.5 fell back to its cache when the registry was unreachable
  # ("using cache instead") and exited 0 on a clean cache; Hex 2.7 fails
  # by itself ("could not be fetched"), but HEX_OFFLINE still audits the
  # cache silently. Both message forms are kept (follow-up 32).
  defp strict_hex_audit(_args) do
    if System.get_env("HEX_OFFLINE") not in [nil, "", "0", "false"] do
      Mix.raise("hex.audit.strict: HEX_OFFLINE is set, the audit would run on a stale cache")
    end

    {output, status} =
      System.cmd(System.find_executable("mix"), ["hex.audit"], stderr_to_stdout: true)

    Mix.shell().info(String.trim_trailing(output))

    cond do
      output =~ "Failed to fetch" or output =~ "using cache instead" or
          output =~ "could not be fetched" ->
        Mix.raise("hex.audit.strict: registry unreachable, the audit ran on a stale cache")

      status != 0 ->
        Mix.raise("hex.audit.strict: hex.audit failed (exit #{status})")

      true ->
        :ok
    end
  end

  # mix_audit ignores the result of its own `git pull` / `git clone` of
  # the advisory database and then audits a stale copy. Sync it here
  # first and fail on any git error; its own pull is then a no-op.
  defp strict_deps_audit(_args) do
    repo =
      Path.join([System.user_home(), ".local", "share", "elixir-security-advisories-mirego"])

    {output, status} =
      if File.dir?(repo) do
        System.cmd("git", ["-C", repo, "pull", "--rebase", "--quiet", "origin", "main"],
          stderr_to_stdout: true
        )
      else
        System.cmd(
          "git",
          ["clone", "--quiet", "https://github.com/mirego/elixir-security-advisories.git", repo],
          stderr_to_stdout: true
        )
      end

    if status != 0 do
      Mix.raise("deploy.audit: advisory database sync failed (exit #{status})\n" <> output)
    end

    Mix.Task.run("deps.audit")
  end

  defp review_date_problem(raw, today) do
    case Date.from_iso8601(String.trim_trailing(raw, ".")) do
      {:ok, date} ->
        if Date.compare(date, today) == :lt, do: "review date #{date} has passed"

      {:error, _} ->
        "unparsable review date #{inspect(raw)}"
    end
  end
end
