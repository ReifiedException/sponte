# The org structure and the manager's view — lens, entry with a reason, circles

*2026-08-20. Igor's decisions; a continuation of `visibility.md` — the
second part of the visibility semantics. A post-MVP mechanic designed
deliberately before any real use: the phase rule is kept because this is
discussion, not code. A single team where everyone is involved in
everything does not test it; an environment with boundaries does.*

*Addition of 2026-08-20: Igor's decision to implement circles (the entity
and membership — task 022) ahead of real use — a recorded departure from
the phase rule, on the model of visibility. The lens, entry with a reason,
addressing and attestation follow as separate tasks once circles have been
tried. Consent on joining a circle covers the full grant (lens + entry)
from day one; otherwise switching the lens on over existing memberships
would devalue informed consent after the fact.*

## The problem

Two requirements without which the product will not be accepted:

1. Not everyone in a company should know everything — closed by
   `visibility.md` (need-to-know by involvement), not touched here.
2. "It is not that I am forbidden to see it; I don't need to see it" — a
   manager is by default aware of the tasks their people are involved
   in. Involvement does not solve this: a manager with no connecting
   fact sees nothing.

Requirement 2 is about awareness, not about the right. The decision
gives two instruments without touching the right.

## The idea

The right to see remains derived from involvement — without a single
configurable bit. The relation "this person is in my circle" gives the
holder of the circle:

- **A lens.** The holder sees the presence and temperature of the
  circle's members: "Petrov is in 5 tasks, one has cooled, one has been
  waiting for three days". Tasks the holder is not involved in appear as
  anonymous rows — no title, no list of the involved. The lens gives no
  power and does not rank people (the ban on performance tables is
  already in concept-v4).
- **Entry with a reason.** The holder can step into a member's task in
  one act: the screen warns that the entry will be recorded and
  visible; a reason is mandatory (the reopening pattern); the entry is
  a journal event visible to all the involved; it creates ordinary,
  only-growing involvement. The title and the content are opened by the
  act of entry. The condition is purely mechanical: no connecting fact
  plus a circle relation; the system needs no "understanding".

This is not request-access: nobody approves anything and nobody waits.
Self-service with a trace.

### Uniformity of the warning

The screen fires on every entry by right of a circle — into a task
about buying stationery just as into a sensitive one. A signal that is
the same for every door carries no information about what is behind the
door. The leak "there is a secret here" would come from differential
behaviour ("this task cannot be entered"), which arises exactly with
flags. The absence of flags is the condition for the warning being
uninformative; the two hold together.

## Circles

There is no directory of groups. A circle is an entity next to the core:

- **Creation is free**, ad hoc, without an admin and without matching
  the staff chart. Anyone can hold a circle: a manager, a tech lead, a
  mentor, a deputy for the duration of a holiday.
- **Membership is by invitation only**: accept / decline / leave; the
  same machinery and fates as invitations to tasks. One-sided inclusion
  is assignment, forbidden by the first principle (sua sponte).
- **Consent is informed.** The acceptance dialog spells out the grant:
  "you let N see your tasks and step into them with a record" — and the
  irreversible tail: leaving the circle switches the lens off, but the
  tasks the holder has already entered stay visible to them forever.
- **Membership is not monotonic** — unlike involvement in a task. Left
  — the lens is off. A circle resembles a task only in the mechanics of
  entry; a circle has no completion, no waits, no temperature.
- **Symmetry.** A person sees every circle they are in — that is,
  everyone who holds a lens over them. The principle "the circle of
  visibility is always visible", turned upward.
- Disabling an account (dismissal) ends the person's memberships and
  lenses — the admin perimeter works as before.

### Attestation of a name

A circle has two functions with different trust models. **The lens**:
visibility flows from members to the holder, the grant is each
member's consent; there is nothing to spoof, ad hoc is safe.
**Addressing** ("waiting for Accounting" opens the task to the members
of the circle): the name is the trust anchor for a third party; a fake
"Accounting" would collect visibility of other people's tasks.

So the only admin operation on circles is attestation: an "official
circle" badge plus a short description, both fixed at the moment of
attestation. Editing the name or the description removes the badge
until it is attested again — otherwise bait-and-switch: a circle is
attested as "Stationery purchasing" and rewritten into "Offer
approvals". Unofficial circles live freely, with a self-written,
explicitly unattested description. At the point of addressing
everything needed for the norm "think whom you are calling" is visible:
the name, the badge, the attested description, the members.

The admin leaves creation and membership and stays in attesting names —
the line "the perimeter is administrative, the graph is not" narrows
further.

## An invitation opens the task — confirmed

An informed acceptance or refusal of an invitation is impossible
without reading the actual task (a two-layer "abstract before consent"
was rejected: the title is the smallest unit of leakage, and a blind
refusal is worse than an informed one). The decision to open is made by
the inviter through the act itself; the inviter answers for the leak.
Widening a task's circle is agreed with nobody — it is "loud": an
invitation with a visible reason, seen at once by all the involved
through the journal.

## Accepted prices

- The existence of a task closed to the holder leaks as an anonymous
  row of the lens. The same coin as "a link is a fact without a title".
  Hiding rows would make the lens lie ("your people are in 14 tasks"
  when there are 17), and an unreliable picture is the product's main
  counter-signal.
- Hostile cases (a complaint about the holder of a lens involving a
  member of their circle) are protected by the trace, not by a ban: the
  damage is done on reading, the trace only deters. Accepted with open
  eyes: conflict and investigation material is not the product's genre;
  it belongs outside the system.
- Consent to a circle may be nominal under pressure ("accept the
  invitation, or else…"). Accepted: a ritual with a record is better
  than silent assignment; refusal and leaving are visible events that
  become an organizational fact outside the system.
- The staff chart and the structure of circles diverge; a manager by
  the chart may have no lens. Not a side effect but the principle "the
  org structure is orthogonal to the task": the lens reflects real
  working relations, not the HR scheme.
- The right of entry belongs only to the holder of a circle the person
  is in; it is not inherited up a chain.
- The lens reads the current state of circles — it is an instrument,
  not involvement, and therefore not monotonic.

## Anchors

- **Zanzibar / ReBAC** (SpiceDB, OpenFGA): access is a traversal of a
  graph of relations, zero ACLs on the object. Our journal holds the
  same tuples, with one difference: relations are not assigned, they
  are derived from the facts of work.
- **Object capabilities**: access is a set of unforgeable keys; rank is
  derived from access, not the other way round (the NASA anecdote: a
  badge opens N rooms — and each entry is recorded).
- **Break-the-glass in medicine**: emergency access is closed by
  default, opened with a mandatory reason, and every case is audited.
- **X-Road (Estonia)**: a citizen sees which officials looked at their
  data; the transparency of the trace disciplines more strongly than a
  ban.
- **The deterrent effect of a warning has been measured**: a controlled
  study in a large medical centre — a warning about recorded access
  reduced repeat violations by about 95% (4/219 against 90/225).
  https://pmc.ncbi.nlm.nih.gov/articles/PMC9008494/
- **Slack**: an admin sees that a private channel exists but not its
  content; privacy is chosen at creation and cannot be undone — the
  same monotonicity, toward closedness.

## Rejected options — and why

- **A circles container / access groups.** ACLs under another name: a
  second source of truth about visibility; "why does Petrov see this?"
  is no longer answered by the journal; the permissions administrator
  returns.
- **Full involvement by org graph** (a manager automatically sees the
  content of subordinates' tasks). Participants no longer know their
  circle of visibility; counter-examples: "a complaint about Ivanov" is
  visible to Ivanov; "waiting for Marina" opens the task to her manager
  without the will of the author of the wait.
- **Entry by consent of the participants** — request-access: the queue
  and the negotiation leave the system together with coordination.
- **A seal "the circle may be widened only with everyone's consent"**:
  it collides with the mechanics of waits ("waiting for Marina" is a
  form of invitation); it either blocks the holder's entry (a
  differential signal "there is a secret here") or fails to protect the
  main case; N-of-N unanimity is blocked by one person's absence. The
  general conclusion of the analysis: any protocol for changing a
  circle chooses between protecting the absent and liveness — there is
  no third option.
- **Lazy consensus** (silence is consent, an objection window): the
  absent (holiday, illness) are not protected — it weakens the problem
  without solving it.
- **A flag that screens a task from the lens**: the first configurable
  bit of visibility and a differential signal; rejected together with
  the seals.
- **One-sided inclusion in a circle by the holder**: assignment; it
  contradicts the name of the product.
- **An admin directory of membership**: unnecessary with membership by
  consent; a queue to the admin is a bottleneck (the argument of
  `visibility.md`).

## Open forks ⚠

- Vocabulary: "circle", "holder", "step in with a reason" — to be
  chosen for uk/en/ru; the interface still has no "access", "rights"
  or "access group".
- A circle as the addressee of a wait: does a new member see tasks
  where the circle was named before they joined (the classic question
  of Zanzibar-style systems — inheriting history under dynamic
  membership).
- The matrix case: a person in several circles means several lenses;
  what density of views is acceptable.
- The life cycle of circles: dead ad hoc circles, dissolution, handing
  over the holding.

## To be checked in real use

A single team where everyone is involved in everything tests none of
this. An environment with boundaries (HR, contractors, a neighbouring
department) gives the metrics:

- how often people enter by right of a circle, and the share of
  "entered where they had no business" as judged by the task's
  participants;
- the number of circles and lenses per person;
- the share of accepted invitations to circles (staying close to 100%
  is a sign that consent is nominal);
- incidents of wrong addressing (spoofing, circles with the same name).

Thresholds are to be set before such use begins, not after — otherwise
the threshold will be fitted to the fact.
