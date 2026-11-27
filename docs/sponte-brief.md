# Sponte — Project Brief

*Written August 2026, last revised November 2026. A digest of the context needed to work on the project. The full concept is in `concept-v4.md` (Russian), the clickable prototype in `design/board-prototype-v2.jsx`.*

## What it is

A coordination system for work without manual statuses or workflow designers. Several people independently step into a task, do their part and step out, keeping the shared context and the links. State is derived from who is present and what they have explicitly declared they are waiting on, not from dragging cards.

The core of the product: **voluntary participation + explicit waits + visibility for the requester**. The event-driven journal is how it is built, not a promise made to the user.

The mechanic fits in one line: *step into a task → do your part → say "my part is done" → step out*. One branch: if your part cannot move without something external, say what you are waiting on. A person with no IT background must be able to read the product without training.

## The name

**Sponte** — from Latin *sua sponte*, "of one's own accord". It names the first principle: nobody can be assigned, only invited. Landing line: *of one's own accord*.

Checked (Aug 2026): no collisions in Western B2B SaaS; existing bearers of the name are a Brazilian school system (pt-BR market only) and a Texas oil and gas company. Rejected candidates: Avow (a live Berlin adtech brand), Kolo (overloaded), Toloka (Yandex), Evol (reads as "evil"). **Still to do:** a WIPO/EUIPO trademark search, a domain check, and the reaction of a native English speaker to the word, blind.

## Principles

Minimum coercion, maximum visibility. Participants are responsible actors. State is derived, not declared. Work is a graph, not a hierarchy. The org structure is orthogonal to the task.

## Five fixed semantic decisions

1. **"My part is done" ≠ "Complete the task".** The first is a participant stepping out, the second is a statement that the shared result exists. Different buttons, different words.
2. **Completing a task while active participants remain does nothing to them.** They see it and either step out themselves or reopen.
3. **Reopening** is open to any participant (current or former) and any observer; a reason is mandatory; the author does not become an active participant.
4. **A hard link forbids exactly one thing** — completing the dependent task before the required one. Everything else is visibility.
5. **"Everyone is waiting" = waiting** (a known state, reasons visible) ≠ **cooling** (neither events nor declared waits — a signal that the picture is unreliable). Cooling thresholds: 5/10 calendar days, MVP constants.

## Key mechanics

- Invitation instead of assignment: accept / decline / redirect; every invitation is an entity with its own fate
- A wait is always personal ("waiting for accounting to answer") and its age is visible; a task is "waiting" when all active participants wait
- A task is born from a requester's request — the requester is automatically an observer and sees the picture without asking "so how is it going?"
- After stepping out, an active participant naturally stays on as an observer
- Roles: active / observer only. No workflows, columns or configurable statuses
- Time tracking is an optional light mark, per participant
- An estimate of when your own part will be done is a voluntary personal statement with a visible age; the task forecast is derived, not stored (decision of 2026-08-14, semantics and boundaries — `docs/estimates.md`)
- Task visibility is derived from involvement (participation, observation, invitation, being named in a wait) — the minimum necessary disclosure without ACLs or a permissions administrator; involvement is irreversible, narrowing the circle means a new task (decision of 2026-08-19, semantics and boundaries — `docs/visibility.md`)
- Files in tasks are material in the genre of a comment: the blob lives outside the journal, the journal holds an event with metadata, anyone who sees the task can download, removal erases the blob and keeps the fact (decision of 2026-08-19, semantics and boundaries — `docs/attachments.md`)
- Language is a setting of a person, not of an organization (uk/en/ru); free text stays in the author's language

## Architecture (decisions, not wishes)

- **Elixir/Phoenix + PostgreSQL.** The event journal is the source of truth, append-only; projections (task, participation, link, invitation) are updated in the same transaction
- Optimistic concurrency on `(task_id, version)`; `occurred_at` / `recorded_at` are separate
- The states moving / waiting / cooling are **not stored** — computed on read from `last_activity_at` and declared waits
- **The public contract is the journal API with a cursor**; Phoenix PubSub is only a "there is something new" signal for live subscribers, not a delivery mechanism
- Integrations are adapters: separate processes with their own tokens, events with `actor_kind: integration`. The first candidate (after the MVP) is Slack: board → App Home, invitations → buttons in a message, "you are waited on" → DM, digest → a morning message
- `content_revised` (an edit with history) ≠ `content_redacted` (hiding a secret or personal data) — different rights and meaning
- A GenServer per task is an optimization, not a condition of correctness
- The manager's view is "the org structure as a lens": circles-by-consent live next to the core, views are computed over the journal. The lens gives no power and does not rank people (no per-person performance tables). Not part of the MVP; the semantics are designed (decision of 2026-08-20) — `docs/org-lens.md`: a lens without titles, entry by the circle holder with a mandatory reason and a visible trace, circle membership by invitation, the admin only attests names

## Notifications (MVP)

One policy, no settings: immediately — only what requires action (an invitation, "someone is waiting on me", my task reopened); everything else — a daily digest.

## Validation

*Section rewritten in November 2026.* A pilot planned for an internal team was cancelled. Validation moves outside: the repository is public.

**Assumed environment:** a group of contributors working on one project in their spare time. A hypothesis, not tested: organizations with tight control over the people doing the work will find Sponte's deliberate limits unacceptable (nobody can be assigned, people are not ranked, visibility is not administered); voluntary groups will not.

**What counts as validation:** a real group doing real work in Sponte. Responses to publications are a signal of interest, not validation.

**Main metric:** it used to be the share of cases where the requester understood the state of things without asking the person doing the work. In a group with no requester it has no addressee. ⚠ Needs a decision: what to measure in the new environment.
**Main counter-signal** (stands): people work but stop reflecting their waits and exits — the picture is pretty but unreliable. An unreliable picture is worse than a Jira nobody trusts.

Hypotheses under test (the earlier ones, still valid): whether the mechanic is enough without coercion; errors of the single notification policy; "cooling is visible to everyone" against the team–manager dynamic; the fate of invitations (accepted / declined / ignored); false coolings.

Open questions of the new environment (questions, not decisions — by the phase rule they go to discussion first):

- how a newcomer finds a task when visibility is derived from involvement and an invisible task is indistinguishable from a nonexistent one;
- what remains of the core "visibility for the requester" when tasks are born inside the group and not from a requester's request;
- the 5/10 calendar-day cooling thresholds against the rhythm of spare-time work;
- there is no link between a task and code (a commit, a merge request), and such groups usually live in a tracker next to the repository.

## UI (see the prototype)

The personal board is the center of the product, four zones: Doing / Waiting / Asked to step in / Watching. Instead of a status there is a "picture" ("2 working, 1 waiting · activity yesterday") in serif italics. The temperature edge of a card: moving — ochre, waiting — blue, cooling — fading. Palette: paper #FAFAF7, ink #1F2421, spruce #2F5D50 (actions). Fonts: IBM Plex Sans + Spectral. The team view is a list with pictures and a graph of links; there are no drag-and-drop columns.

## The vocabulary is part of the core

The interface has no words like event/dependency/participation/blocked. The vocabulary is chosen for each language, not translated: вошёл / Step in; моя часть закончена / My part is done; завершить задачу / Complete the task; стоит — причины видны / waiting — reasons visible; Дождался / Got it.

## Status

*Updated in November 2026.* The desk phase is closed (concept v4, two rounds of external review, a prototype in three languages). The MVP described in the concept is written. The pilot was cancelled — see "Validation". The licence is Apache-2.0.

The phase rule: do not extend the concept with new entities until a real group of users has tested the existing ones.
