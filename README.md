# Sponte

[Русский](README.ru.md) · [Українська](README.uk.md)

A coordination system for work done by several people at once. No manual
statuses, no workflow designer. Nobody is assigned: people step into a task of
their own accord, say what they are waiting on, do their part, and step out.
The state of a task is derived from who is present and what they have
declared — nobody types it in.

The name is from Latin *sua sponte*, "of one's own accord".

> **Step in → do your part → say "my part is done" → step out.**

![A personal board in four zones — Doing, Waiting, Asked to join, Watching. Each card says how many people are working or waiting and when there was last activity; the colour of its edge shows whether the task is moving, cooling or cold.](docs/images/board-en.png)

## What is different from a tracker

- **Invitation, not assignment.** An invitation can be accepted, declined or
  redirected. There is no "assignee" field.
- **State is derived, not declared.** A task is moving, waiting or cooling.
  "Everyone is waiting" is a known state with visible reasons. "Cooling" means
  no events and no declared waits — a signal that the picture may be wrong.
- **"My part is done" is not "the task is complete".** Two different events,
  two different buttons.
- **Two roles: active and observer.** No columns, no configurable statuses,
  no workflows — not in the schema, not in the API.
- **Visibility follows involvement.** You see a task if you take part in it,
  observe it, were invited to it, or someone is waiting on you. No ACLs, no
  privacy flags, no permissions administrator. Involvement is not revoked.
- **No rankings of people.** There are no per-person performance tables, and
  none are planned.

These limits are deliberate. A team that needs to assign work and measure
people will find Sponte the wrong tool.

![A task page: its state and picture line, who is in it with their estimates, a link to the task whose result it uses, and the history of what people did.](docs/images/task-en.png)

![The whole picture as a graph: a chain of hard links — a task that can't finish before the one it points at — and a dashed soft link to a task whose result another one uses.](docs/images/graph-en.png)

## Status

The MVP described in the concept is written and tested. It has not been used
by a real team yet; a planned pilot did not happen. The open questions that
only real use can answer are listed in `docs/sponte-brief.md`.

## Stack

Elixir / Phoenix LiveView, PostgreSQL, Oban. The event journal is the single
source of truth and is append-only; projections are updated in the same
transaction as the event. Task states are computed on read, never stored.
The interface speaks Ukrainian, English and Russian — language is a setting
of a person, not of an organization.

## Running it locally

You need PostgreSQL and the Erlang and Elixir versions pinned in
`.tool-versions`; with mise installed, `mise install` in the repository
gets both.

In development the application connects to PostgreSQL on `localhost` as
the role named in `PGUSER`, or your operating-system user name, without a
password. That role must be allowed to create databases.

```sh
mise install
mix setup
mix phx.server
```

Then open [`localhost:4000`](http://localhost:4000). Registration is open
in development. Sign-in is by emailed link; the emails land in
`/dev/mailbox`.

To fill the board with demo data, register an account first, then run:

```sh
SEED_OWNER_EMAIL=you@example.com mix run priv/repo/seeds.exs
```

To run Sponte for other people, see `docs/deployment.md`.

## Documents

| | |
|---|---|
| `docs/user-guide.md` | What the product does, screen by screen |
| `docs/sponte-brief.md` | Short context: principles, decisions, status, open questions |
| `docs/visibility.md`, `docs/org-lens.md`, `docs/estimates.md`, `docs/attachments.md` | Decision records, with the rejected alternatives |
| `docs/journal-schema.md` | Journal implementation decisions |
| `docs/deployment.md` | Single-server deployment |
| `docs/concept-v4.md` | The full concept as written in August 2026 (Russian) |
| `design/board-prototype-v2.jsx` | Clickable UI prototype, three languages |
| `CLAUDE.md` | The fixed decisions and conventions an AI coding agent must follow |
| `SECURITY.md` | How to report a vulnerability; known limitations |

## Development

The README screenshots are regenerated with `tools/screenshots/run.sh` (its
own database and port; see `tools/screenshots/README.md`).

The tests connect to PostgreSQL as the role `postgres` with the password
`postgres` (`config/test.exs`).

Before committing, run `mix precommit`. It stops at the first failing gate:

* `runtime.check` — the running Elixir/OTP must match `.tool-versions`
* `compile --warnings-as-errors`
* `exceptions.check` — every exception below is targeted and dated
* `sobelow --config` — security scan, threshold Low
* `credo --strict` — lint, default checks
* `dialyzer --list-unused-filters` — types; a stale ignore entry fails too
* `hex.audit.strict` — retired packages and advisories; an unreachable
  registry fails the gate instead of falling back to the cache
* `format`, `test`

`infra/deploy.sh` additionally runs `mix deploy.audit` (`mix deps.audit`
after a checked sync of its advisory database) before pushing to the server.

Exceptions are point exceptions with a reason, an owner and a
`Review by: YYYY-MM-DD` date that `exceptions.check` enforces:

* Sobelow — `# sobelow_skip ["Module"]` above the function or pipeline,
  the dated comment right above it; never `ignore` or `.sobelow-skips`
* Dialyzer — one `{file, warning_type}` entry in `.dialyzer_ignore.exs`,
  never a pattern
* Advisories — `hex: [ignore_advisories: [...]]` in `mix.exs`, with the
  reason the vulnerable path is unreachable in this application

## How it was built

The decisions are mine; the implementation is Claude Code's. Each change
starts as a written task with acceptance criteria, forks that need a human
decision are marked and left for me, and the result is reviewed against a
written code policy before it is accepted.

Comments and documents refer to those working papers by number — "task 008",
"follow-up 16", "policy §9.1". The papers themselves are internal and are not
part of this repository.

## License

Copyright 2026 Igor Karpov. Licensed under the Apache License, Version 2.0 —
see `LICENSE`.

The IBM Plex Sans and Spectral fonts in `priv/static/fonts/` are third-party
software under the SIL Open Font License 1.1 — see
`priv/static/fonts/README.md`.
