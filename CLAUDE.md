# Sponte

A coordination system for work without manual statuses or workflow designers. People step into a task of their own accord, declare what they are waiting on, do their part and step out; state is derived from presence and declared waits, not from dragging cards.

Full context: `docs/sponte-brief.md` (the digest, read it first), `docs/concept-v4.md` (the full concept), `design/board-prototype-v2.jsx` (clickable UI prototype, three languages).

## Phase rule

Do not extend the concept with new entities until a real group of users has tested the existing ones (the pilot in an internal team was cancelled in November 2026 — see "Validation" in `docs/sponte-brief.md`). New mechanics go to discussion first, not to code.

## Architecture — fixed decisions

- Stack: **Elixir/Phoenix + PostgreSQL**
- The event journal is the single source of truth and is **append-only** (enforced by a database trigger). Projections (task, participation, link, invitation) are updated **in the same transaction** as the event
- **The only write path into the journal is `Sponte.Journal.append/5`**: an advisory lock serializes writes, otherwise the bigserial cursor loses events on out-of-order commits. Implementation decisions — `docs/journal-schema.md`
- Optimistic concurrency on `(task_id, version)`; `occurred_at` and `recorded_at` are separate fields
- The states moving / waiting / cooling are **not stored** — they are computed on read from `last_activity_at` and declared waits. Cooling thresholds: 5/10 calendar days, MVP constants
- The public contract is the journal API with a cursor. Phoenix PubSub is only a "there is something new" signal, not a delivery mechanism
- `content_revised` (an edit with history) ≠ `content_redacted` (hiding a secret or personal data) — different rights and different meaning
- Files: the blob lives outside the journal (local disk behind an adapter), the journal holds an event with metadata; download inherits the task's visibility and is served only as `Content-Disposition: attachment` (inline user content is XSS). Semantics — `docs/attachments.md`
- A GenServer per task is an optimization, not a condition of correctness
- Integrations are adapters: separate processes, their own tokens, events with `actor_kind: integration`. The first one (after the MVP) is Slack
- There are exactly two participation roles: active / observer. No workflows, columns or configurable statuses — neither in the schema nor in the API
- **Task visibility is derived from involvement** (participation, observation, invitation, being named in a wait) and is not configurable: no ACLs, no privacy flags, no permissions administrator. Visibility only grows; there is no revocation. The admin perimeter is accounts, groups, integrations and redaction — not the visibility of individual tasks. Semantics and boundaries — `docs/visibility.md`

## Semantics — do not break

1. "My part is done" (a participant steps out) ≠ "Complete the task" (a statement that the shared result exists) — different events
2. Completing a task while active participants remain does nothing to them
3. Any participant (former ones included) and any observer can reopen a task; a reason is mandatory; the author of the reopening does not become an active participant
4. A hard link forbids exactly one thing: completing the dependent task before the required one
5. "Everyone is waiting" = waiting (a known state) ≠ cooling (no events and no declared waits — a signal that the picture is unreliable)
6. Only the involved see a task; involvement is irreversible. Narrowing the circle means a new linked task, not revoking visibility. A link to an invisible task shows the fact without the title; an invisible task is indistinguishable from a nonexistent one

## Vocabulary

The interface has no technical words (event, dependency, participation, blocked). The vocabulary is chosen for each language (uk/en/ru), not translated word for word. Language is a setting of a person, not of an organization. Technical terms are fine in code; at the UI boundary only the product vocabulary is allowed.

## How the work goes

The maintainer's working repository is private; the public repository is a snapshot of it. Tasks for Claude Code, the follow-up list and the code policy are internal working papers and are not part of the public snapshot. Comments and documents refer to them by number ("task 008", "follow-up 16", "policy §9.1").

In the working repository:

- tasks live in `tasks/NNN-slug.md` (numbering is continuous);
- forks that need a human decision are marked `⚠ Требует решения` — do not choose for the human;
- a finished task moves to `tasks/done/`;
- small review items go to `tasks/follow-ups.md`: look through them, close them by their triggers, mark `[done]` with a SHA and date.

## Repository conventions

- Branch `main`. In the working repository the remote is SourceHut; after committing an accepted task — `git push`
- The public copy is on GitHub, as a snapshot without history: `git archive HEAD` → a separate commit in the public repository (Igor's decision, 2026-11-25). What stays out of the snapshot is listed in `.gitattributes` (`export-ignore`): `tasks/` and `docs/ai-code-policy-elixir.md`. Do not name internal hosts, addresses or domains in published files
- The firewall is nftables everywhere (declarative `/etc/nftables.conf`), not ufw, unless explicitly stated otherwise
- The runtime version manager is mise, reading `.tool-versions` from the repository, unless explicitly stated otherwise
- Dependencies and the runtime are kept fresh (Igor's decision, 2026-11-21). At the start of every task that changes `mix.exs`/`mix.lock`, and before every deploy — `mix hex.outdated`. Patch and minor updates within the `mix.exs` constraints are taken at once, in a commit separate from substantive changes, with `mix precommit` green. Fixes for vulnerabilities with a reachable or unassessed path — immediately; if a vulnerability is closed by an exception under policy §5.3, the general 7-day hold applies; other releases younger than 7 days are not taken. Major package versions and a change of the Elixir/OTP branch are Igor's decision, the runtime by the procedure in policy §8.2; inside the pinned runtime branch — the latest patch
- Commits in English, imperative mood
- All comments and documentation in code (`#`, `@doc`, `@moduledoc`) are in English
- The Phoenix application lives in the repository root
