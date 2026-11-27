# Demo data around the owner account (task 009):
#
#     SEED_OWNER_EMAIL=owner@example.com mix run priv/repo/seeds.exs
#
# The owner must already exist (register through the app first).
# Without SEED_OWNER_EMAIL the seed prints a hint and does nothing, so
# `mix setup` and `mix ecto.reset` on a fresh clone still finish.
# Re-running refuses: the journal is append-only, there is no selective
# cleanup — to start over, wipe the database wholesale.
case System.get_env("SEED_OWNER_EMAIL") do
  owner_email when owner_email in [nil, ""] ->
    IO.puts(
      "demo seed: skipped — set SEED_OWNER_EMAIL to a registered user's address " <>
        "and run `mix run priv/repo/seeds.exs`"
    )

  owner_email ->
    case Sponte.DemoSeed.run(owner_email) do
      {:ok, summary} ->
        IO.puts(
          "demo seed: #{summary.people} people, #{summary.tasks} tasks, " <>
            "#{summary.events} events around #{owner_email}"
        )

      {:error, {:owner_not_found, email}} ->
        IO.puts(:stderr, "demo seed refused: no user #{email} — register the owner first")
        System.halt(1)

      {:error, :already_seeded} ->
        IO.puts(
          :stderr,
          "demo seed refused: *@example.com users already exist — not duplicating"
        )

        System.halt(1)
    end
end
