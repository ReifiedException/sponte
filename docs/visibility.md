# Task visibility — decision and semantics

*2026-08-19. Igor's decision; a deliberate extension of the concept made
before any real use — a recorded departure from the phase rule. "Everyone
sees everything" in the MVP was an implementation shortcut, not a decision
of the concept: the brief promises visibility **for the requester** and
the involved, not for everyone. The starting principle is the minimum
necessary disclosure. Implementation — tasks 019 (a single read point) and
020 (derived visibility).*

## The idea

Visibility is **derived from involvement, not configured** — the same
move as with task states. There is no "who can access this task" field
that somebody fills in; there are no access lists, no privacy flags and
no permissions administrator. A person sees a task if the journal holds
a fact that connects them to it:

- a participant — current or former;
- an observer (the requester automatically, when a task is created from
  a request);
- an invitee — whatever became of the invitation, including those who
  declined or redirected: they were called, they knew about the task;
- someone named in another person's wait: "waiting for Marina" makes the
  task visible to Marina, otherwise "you are waited on" does not work. A
  wait is a form of invitation.

With no connecting fact the task does not exist for that person. Not
because it was closed to them, but because they are not involved. The
answer to "why does Petrov see this?" is always in the journal, and it
is the same as the answer to "what does he have to do with it?".

## Semantics

- **Involvement is irreversible — visibility only grows.** Stepping in,
  an invitation, being named in a wait open the task with its whole
  history (a new participant gets the full context — a promise of the
  product). Visibility is never revoked: a former participant sees the
  task and its continuation forever. This keeps the fixed decisions
  without reservations — reopening by former participants (decision 3)
  and "whoever steps out naturally stays on as an observer".
- **Narrowing the circle means a new task, not revocation.** If you
  want to continue the discussion with details that not all the involved
  in the old task should see, create a new task with the right circle
  and link it to the old one. This is a norm of the user guide, not a
  mechanism. The same move — compartmentalization — is known from
  classified environments, but here it is expressed through the
  product's ordinary mechanics. A mistaken invitation is treated the
  same way: awareness cannot be undone, the sensitive part moves to a
  new task.
- **The circle of visibility is always visible.** The task page shows
  everyone who sees it — participants, former participants, observers,
  invitees with the fate of their invitation. Without this the new-task
  rule does not work: one cannot decide whether a new circle is needed
  without seeing the old one.
- **A link to an invisible task is a fact without a title.**
  "Completion is held back by a task you cannot see": what leaks is the
  fact of existence, not the content and not the title. The hard
  constraint keeps working truthfully; the new-task rule is not
  devalued by linking (Igor's decision, 2026-08-19, chosen over
  "show the title" and "forbid links across the boundary" — the latter
  would break the case "an offer waits for a closed approval of the
  salary range").
- **An invisible task is indistinguishable from a nonexistent one.**
  Following a direct link gives the same answer as a nonexistent id.
  "No access" would confirm existence.
- **Negotiating visibility happens outside the system.** There is
  deliberately no "request access" mechanism: people talk, decide, and
  the result returns to the system (an invitation). A requirement
  follows: an invitation must cost one click from any place where the
  need arises, otherwise after the call somebody shares their screen
  and coordination leaves the journal — the main counter-signal.
- **Attention ≠ stream ≠ right.** The right to see is derived and
  permanent; what lies on the board and what notifications arrive is
  managed by the person separately. "The task dropped off the radar"
  is about the board and the stream, not about the right.
- **One's own events are always visible.** "What I was busy with" is a
  projection of the journal by one's own `actor_id`; reporting is an
  artefact of the person, who builds it and hands it over themselves.
  It is not a manager's view (the ban on per-person performance tables
  is already in concept-v4).
- **The perimeter is administrative, the graph is not.** Administration
  exists and is necessary: accounts (a dismissed person loses access
  at once — by disabling the account, not by "stepping out
  voluntarily"), the directory of groups, integration tokens,
  `content_redacted` on legal grounds. But there are no administrator
  operations on the visibility of individual tasks: the administrator
  does not decide who sees a task. (Refined 2026-08-20, `org-lens.md`:
  there is no directory of groups — circles are created freely,
  membership is by invitation; the admin only attests the names of
  official circles.) The reasoning: a queue of requests to an
  administrator is a bottleneck and a detour through messengers;
  managing awareness is hidden assignment that gets around "invitation
  only" one floor below.

## Consequences for reading and the journal API

- The team view and the graph become **personal subgraphs**: everyone
  sees their own component. Nobody has an "everything" view any more,
  managers included (the lens — see the boundaries).
- `events_after` for viewer consumers is filtered by visibility. The
  cursor position stays global; "read up to N" no longer means "saw
  everything up to N" — this is fixed in the API contract. Growing
  visibility (stepping into a task) means "a past has appeared under
  the cursor" — the client needs to resynchronize the task through
  `task_events` (it returns the whole history of a visible task).
- System consumers (the notification router) read the whole journal —
  they are part of the server; what is scoped is delivery, and that is
  personal by construction (an invitation, "you are waited on", the
  digest of what one observes).

## Boundaries — what is deliberately not done

- No levels, classifications, access groups or ACLs — the only source
  of visibility is involvement.
- No closing after the fact: an event handed out by cursor is not
  recalled. Noticed too late — `content_redacted` plus a new task.
- No two-layer scheme "the picture for everyone, the content for the
  involved" for ordinary tasks — complexity without gain; the title is
  the smallest unit of leakage.
- The manager's lens (post-MVP) sees presence and temperature ("your
  people are in 14 tasks, two have cooled"), not content. Designed on
  2026-08-20 — see `org-lens.md`: rows without titles, entry with a
  mandatory reason and a visible trace, circles by consent.
- The product vocabulary has no "access", "rights", "privacy" or
  "permission" — only the language of involvement.

## Open forks ⚠

- A peer mechanic to "shut the window" (participants close somebody's
  visibility, a reason is mandatory) — **deferred** (Igor's decision,
  2026-08-19): with visibility that only grows and the new-task rule
  the need is not proven. To be revisited if real use shows actual
  cases.
- Leaving the observers (managing attention: removing a task from
  "Watching" without losing the right to see it) — the mechanic is not
  designed.
- Titles in the manager's lens — decided (2026-08-20, `org-lens.md`):
  there are no rows with titles; a title is opened by the act of entry.

## Validation — a stated limitation

A single team where everyone is involved in everything does **not**
test this decision: derived visibility there is indistinguishable from
"visible to all". The test comes in an environment with boundaries
(HR, contractors, a neighbouring department, or an open project with
newcomers). The metric: how often involvement was not enough and
somebody had to intervene in visibility by hand. A noticeable frequency
is a signal that the line "the perimeter is administrative, the graph
is not" does not hold, and that it will have to be widened openly, not
by accumulating exceptions.

The known price of need-to-know, accepted deliberately: one cannot step
into a task one does not know exists; duplicated work in neighbouring
teams is not detected by the system — awareness spreads through human
connections. The historical anchor of that price is the inter-agency
silos of intelligence services; what is taken from them is the
compartment by involvement and the explicit clearance events
(invitation, entry and exit are already in the journal), not the
apparatus of security officers.
