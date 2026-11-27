# Sponte — User Guide

*Describes the build as of August 2026. Everything not marked **Planned** works today.*

Sponte is a coordination system for work done by several people at once. Nobody
is assigned; people step into a task of their own accord, say what they are
waiting on, do their part, and step out. The state of a task is not typed in by
anyone — it is derived from who is present and what they have declared.

The whole mechanic in one line:

> **Step in → do your part → say "my part is done" → step out.**

With one branch: if your part cannot move until something outside your control
arrives, you say what you're waiting on. That declaration is the only thing
Sponte asks of you beyond the four steps above, and it is what lets the system
tell "stuck for a known reason" apart from "nobody has looked at this in a
week".

---

## 1. Why this exists

Every tracker built around columns and statuses has the same failure mode: the
board says one thing and reality says another. A card sits in "In Progress"
because nobody dragged it. Someone asks "how's it going?" in chat, gets an
answer, and that answer never reaches the board. The requester — the person who
actually needs the result — is the last to know anything.

The root cause is that the status is a *separate act of bookkeeping*, detached
from the work. It costs effort, produces nothing, and is therefore skipped.

Sponte removes the bookkeeping step. There is no status field, so there is
nothing to keep up to date. The only things a person declares are things they
would say out loud anyway: *I'm on this*, *I'm stuck on accounting*, *my part is
done*. The picture of the task is computed from those declarations.

**What Sponte optimises for:** the requester understands where things stand
without asking the performer.

**What it trades away:** enforcement. No one can be assigned, no deadline can be
imposed on a person, no workflow can be mandated. If a team needs to compel
work, Sponte is the wrong tool.

**The failure mode to watch for:** people keep working but stop declaring waits
and exits. The board then looks calm and is wrong. A picture that misleads is
worse than a Jira nobody trusts — at least an out-of-date Jira is known to be
out of date. This is the main thing to watch for, and it is worth
saying out loud to everyone who starts using it.

---

## 2. Core concepts

**Task.** A unit of desired result — "what needs to come out of it". Tasks are
not owned by a person and have no assignee.

**Participation.** There are exactly two roles, and no others will be added:

- **active** — you are working in this task ("working");
- **watcher** — you can see everything and comment, but you're not doing the work
  ("watching").

You move between them yourself. Nobody grants roles.

**Invitation.** The only way to bring someone in. An invitation can be
**accepted**, **declined**, or **redirected** to a different person. Declining is
a legitimate outcome, not a failure — it is visible in history and that is the
point.

**Wait.** A personal declaration: *I am waiting on X*. It can optionally name a
person in the task. A wait has a visible age ("waiting for 3 days"). A wait is
personal — a task is not "blocked"; a *person* is waiting.

**Picture.** The one-line replacement for a status:
`2 working, 1 waiting · activity yesterday`. It is computed, never stored.

**State.** Derived at read time, in this priority order:

| State | When |
|---|---|
| **completed** | someone declared the task complete |
| **waiting — reasons visible** | there are active participants and *every one of them* has declared a wait |
| **cooling** | 5+ calendar days with no events and no declared waits |
| **cold** | 10+ calendar days, same condition |
| **moving** | everything else |

Note the asymmetry: "waiting" is a *known* state — the reasons are on screen.
"Cooling" is not a state of the work, it is a warning that **the picture may no
longer be true**. A task where someone is waiting never cools, because a wait is
information.

**Link.** A relation between two tasks, in one of two strengths:

- **hard** — the dependent task cannot be *completed* before the required one is.
  This is the only thing a link forbids about *doing the work*. (The system also
  refuses to create a circle of hard links, since it could never be satisfied.)
- **soft** — pure visibility: "the result of that one feeds this one". It
  forbids nothing.

---

## 3. How Sponte differs from Jira, Trello, Asana

| Familiar tracker | Sponte |
|---|---|
| A task is assigned to a person | A person is *invited* and decides for themselves; they can decline or redirect |
| One assignee | Any number of active participants, each entering and leaving independently |
| Status is set by hand (To Do / In Progress / Done) | There is no status field; the state is computed from presence and waits |
| Columns, swimlanes, drag and drop | No board columns. A personal board with four zones and a shared list/graph |
| Workflow is configured per project | No workflow engine, no configurable states, by design |
| "Blocked" is a status on the task | A *wait* belongs to a person and names what they're waiting on |
| Closing the task = the assignee finished | "My part is done" (personal exit) and "Complete the task" (the shared result) are two different acts |
| Reopening is an admin/reporter privilege | Anyone who was ever in the task can reopen it; a reason is mandatory |
| The requester watches a status field | The requester is automatically a watcher and sees the picture and history |
| Visibility is configured — projects, roles, permissions | You see the tasks you are connected to; nothing is configured (§9) |
| Dependencies drive scheduling and Gantt charts | A hard link prevents exactly one thing: completing too early |
| Silence looks the same as progress | Silence is visible: the task cools and says so |
| Notifications are configurable per user | One policy, no settings (see §11) |
| Time tracking, story points, velocity | Not present. No per-person productivity metrics — deliberately |

### Where the trade-offs bite

Being fair about it, the same design choices are also the reasons a team might
reject Sponte:

- **You cannot force anything.** If people ignore invitations, nothing happens
  except that the ignoring is visible.
- **There is no planning layer.** No sprints, no capacity, no roadmap, no Gantt.
  Sponte tells you what is happening now, not what is scheduled for Q4.
- **No per-person reporting.** There will be no "who closed the most tasks"
  table. If that number is what management wants, Sponte will not produce it.
- **Accuracy is voluntary.** The picture is only as true as people's
  declarations. There is no mechanism that can detect a person who is silently
  stuck — cooling is a hint that something may be wrong, not a detector.
- **No search, no filters, no tags, no priorities, no due dates.** The
  scope is small on purpose.

---

## 4. Getting started

### 4.1 Getting an account

Registration runs on a closed list. Go to **Create an account**, enter your
email — there is no password field. If your address is on the list you get a
confirmation email; if it isn't, you'll see
*"registration is closed: this address is not on the list"*.

Sponte has no invite links into the *system*. Being invited into a *task*
requires that you already have an account.

**Where the list lives (for whoever runs the server).** There is no admin screen
for it. The list is two environment variables read at boot:

| Variable | Meaning |
|---|---|
| `ALLOWED_EMAILS` | comma-separated addresses, e.g. `anna@example.com, boris@example.com` |
| `ALLOWED_EMAIL_DOMAIN` | one domain; every address in it is allowed |

Either may be used, or both. **Both empty or absent means registration is closed
entirely** — that is the deliberate default, not a misconfiguration. Matching is
case-insensitive.

On the server they sit in `/home/sponte/sponte.env` (mode `0600`, outside
git), which `systemd` loads via `EnvironmentFile=` — template in
`infra/sponte.env.example`, deployment details in `docs/deployment.md`. Adding
someone means editing that file and restarting the service; the values are read
once at startup (`config/runtime.exs`).

The same check guards **changing your email** in settings, so an existing account
cannot be moved to an address outside the list. In development and test the
check is off (`:open`).

### 4.2 Logging in

Two ways, both on the same page:

1. **Email me a sign-in link** — enter your address and follow the link in the
   mail. The response is always the same regardless of whether the account
   exists.
2. **Password** — if you set one in your settings. Two buttons: **Log in and
   stay logged in** (remembers the device) and **Log in only this time**.

A sign-in link is single-use and expires.

**Limits on attempts (for whoever runs the server).** Failed password
sign-ins and sign-in emails are limited per email address and per client
address (an IPv6 client counts by its /64 network). Past the limit the page
answers as usual — a wrong password, or "the link is on its way" — and no email
goes out; the window then has to run out. The limits are environment variables
in `/home/sponte/sponte.env`, each `COUNT/MINUTES`; unset means the default, and
a malformed value stops the server from starting. They cannot be switched off.

| Variable | Default | What it limits |
|---|---|---|
| `THROTTLE_PASSWORD_EMAIL` | `5/15` | failed password sign-ins per email address |
| `THROTTLE_PASSWORD_CLIENT` | `20/15` | failed password sign-ins per client address |
| `THROTTLE_MAIL_EMAIL` | `3/15` | sign-in link and registration emails per email address |
| `THROTTLE_MAIL_CLIENT` | `30/60` | sign-in link and registration emails per client address |

**File limits (for whoever runs the server).** Two more variables in the same
file, each a whole number of megabytes; unset means the default, a malformed
value stops the server from starting.

| Variable | Default | What it limits |
|---|---|---|
| `MAX_FILE_SIZE_MB` | `10` | the largest file one may attach |
| `USER_FILE_QUOTA_MB` | `250` | the space one person's files may take, across all tasks |

**Time zone (for whoever runs the server).** Dates on the pages — today's date,
"yesterday", how long a wait or an estimate has stood — follow each person's
browser, with nothing to set. What has no browser uses the server's zone: the
daily digest hour, dates in emails, and the very first render of a page. Set it
with `INSTANCE_TIME_ZONE`, an IANA name such as `Europe/Kyiv` or
`America/New_York`; unset means `Etc/UTC`, and a name the zone database doesn't
know stops the server from starting. The cooling thresholds (5 and 10 days) are
counted on UTC dates for everyone, so a task looks the same to all.

### 4.3 First thing to set

Open **Settings** (top-right menu). Set:

- **Name** — *"How your name appears on boards and invitations"*. Without it,
  everyone sees the part of your email before the `@`.
- **Language** — Українська / English / Русский. The language belongs to *you*,
  not to the organisation: your colleagues can each read the same task in a
  different language. Free text (titles, comments, waits) stays in whatever
  language its author wrote it. Emails follow this setting too. So do the
  small marks around the words: quotes around someone else's text (“text” in
  English, «text» in Ukrainian and Russian), short dates (*Dec 1* / *01.12*)
  and the decimal separator (*1.5 MB* / *1,5 МБ*).
- Optionally an **email change** and a **password**.

The settings page requires a recent login. If you logged in more than 10 minutes
ago you'll be asked to confirm it's you.

---

## 5. Your board (`/`)

Four zones, in this order — plus one indicator: if someone asked you into a
circle (§10), a highlighted line above the zones says who (*"<Name> asks you
into a circle"*, or a count when there are several) and leads to the circles
page. It is deliberately just a pointer: there are no accept buttons on the
board — consent is given only through the dialog on the circles page, where
the circle's description and roster are in front of you. The "Asked to join"
zone below stays purely about tasks.

**Doing** — tasks where you are an active participant. A card shows the title
and the picture line. If someone declared a wait naming you, the card carries a
**"<Name> is waiting for you"** badge and jumps to the top.

> A task where *you* declared a wait leaves "Doing" and appears in "Waiting"
> only. You are in one place at a time.

**Waiting** — the waits you have declared in open tasks, oldest first, each with
its age and the task it belongs to. (If a task gets completed while you are
waiting, your wait drops out of this zone.)

**Asked to join** — invitations addressed to you: who invited you, into what,
why ("Why this person? Scope and timing in a couple of words"), and who the
requester is. Three buttons: **Step in**, **Decline**, **Redirect**.

**Watching** — tasks you watch, freshest activity first.

The board updates live. When anyone anywhere does anything, your board redraws
itself — no refresh.

At the bottom: *"No statuses. Everything you see is derived from what people
did."*

---

## 6. The task page (`/tasks/:id`)

From top to bottom:

- **State line** — `● moving` / `● waiting — reasons visible` / `● cooling` /
  `● cold` / `● completed`.
- **Title and description.** The **Edit** button appears for active participants
  and for the person who created the task (even if they only watch). If there is
  no description yet: **Add a description…**
- **Who's in** — every participant with their role: *working*, *waiting on X ·
  3 days*, or *watching*. If anyone has given an estimate, a forecast line
  appears above the list: *"2 aim to finish their parts by Aug 20 · 1 without an
  estimate"*. This is a picture of parts, never a due date for the task.
  Below the list, under **They also see this task**, — the rest of the circle
  (§9): people who left (*no longer in the task*) and the invited with their
  answer (*invited — no answer yet*, *declined the invitation*, *passed the
  invitation on*).
- **Links** — one line per link, phrased in plain words:
  - *Will use the result of:* (soft)
  - *The result will come in handy in:* (soft)
  - *Can't be completed until this is done:* (hard)
  - *This task is needed for:* (hard)
  
  Each has a **Remove the link** button, available to anyone in the task.
  
  If the linked task is outside your circle (§9), the line keeps the fact and
  drops the title and the link: *Can't be completed until a task you're not in
  is done*. Nothing more about that task is shown — deliberately.
- **Files** — what people attached: the name (click to download), the size,
  who and when. Removing your own file leaves a line in the history — the
  name stays on record, the content is gone.
- **What happened** — the full history in sentences: *"Anna stepped in"*,
  *"You declared a wait: a reply from accounting"*, *"Boris reopened the task:
  the client changed the spec"*. Your own rows say "You". Edited entries show
  the latest text with an **(edited)** mark; hidden entries show only
  *"hidden yesterday: <reason>"* and never leak the original.
- **Action bar** at the bottom — the buttons available to you right now.

---

## 7. How to do the common things

### Create a task

**New task…** on your board → *"What needs to come out of it?"* → optionally
*"Details for the people who'll step in"* → **Create**.

> **Important and non-obvious:** creating a task does **not** put you to work in
> it. You become a **watcher** — the requester's position. The task appears under
> "Watching". If you also intend to do the work, open the task and press
> **Step in**.

### Step into a task

On the task page, **Step in**. You are now active and the task shows up under
"Doing". You can step into a task you were invited to, one you were watching, or
one you simply found in "The whole picture".

### Just watch a task

**Watch** — visible on an open task when you're not in it at all. You'll see
everything and receive the daily digest, without being counted as someone who is
working. (A completed task cannot be picked up as a watcher — step in or reopen
instead.)

### Invite someone

**Invite…** → pick a person → *"Why this person? Scope and timing in a couple of
words"* → **Invite**. The context is not decoration: it is what the invitee reads
before deciding.

The list excludes people already in the task or already invited. Former
participants can be re-invited. If there's nobody left: *"No one to invite:
everyone is already in or invited."*

There is no toast — the confirmation is the new line in "What happened".

### Answer an invitation

From your board, in "Asked to join":

- **Step in** — you become active.
- **Decline** — the inviter sees it. Declining is a normal answer.
- **Redirect** — pick who should get it instead. The invitation keeps its own
  history: who passed it to whom.

### Say what you're waiting on

**I'm waiting on…** → *"What are you waiting on? e.g. a reply from accounting"*
→ optionally pick a person from the task (*"Waiting on someone here?
(optional)"*) → **Declare**.

Two consequences worth knowing:

1. Naming a person is what sends them an email, and puts a *"<Name> is waiting
   for you"* badge on their board — the badge appears on cards under "Doing", so
   a named *watcher* gets the mail but sees no badge. Without a named person, the
   wait is visible on the task but silent.
2. While you're waiting, the other three buttons disappear — **I'm waiting on…**,
   **My part is done**, **Complete the task**. In their place is one button:
   **Got it: <what you were waiting on>**. Press it when the wait ends. (One wait
   at a time, on purpose.)

When every active participant is waiting, the task reads *"waiting — reasons
visible"*. That is a known state, not a problem.

### Say when you think you'll be done

In your own row under "Who's in": **I think I'll be done by…** → a date (not in
the past) → **Save**. It shows as *"aims to be done by Aug 20 · said 2 days ago"*
— the age is deliberate, so a stale estimate looks stale.

Once you've given one, the button in your row reads **Edit**, and the open form
also offers **I no longer know**, which withdraws the estimate. This is not a
commitment and not a deadline; it is a statement with a visible expiry of
credibility. Only active participants can give one, only about themselves, and
only while the task is open.

### Comment

**Comment…** → *"What do you want to say? e.g. a summary of the vendor call"* →
**Send**. Comments are part of the history, not a separate thread.

### Attach a file

**Attach a file…** → pick the file → **Attach**. Anyone currently in the
task — working or watching — can do it; attaching documents to your own
request as its requester is exactly the intended case. The limit is 10 MB
per file, and your files together may take 250 MB — unless whoever runs the
server set other limits; removing a file gives its space back. There are no
previews — files are downloaded, never shown in the browser.

A file is a task material in the same genre as a comment: attached in your
own name, visible to everyone who sees the task, recorded in the history.
There are no versions — a new revision of a document is a new file; the
history is the version history.

### Download a file

Click the file's name under **Files**. Everyone who sees the task can
download — including people who have left it: the file is part of the
history they keep.

### Remove your file

**Remove the file** next to a file you attached. The content is erased and
the download stops working; the history keeps an honest line that the file
was there, with its name. Attached the wrong thing — this is the fix, no
administrator involved.

### Link two tasks

**Link…** → choose the other task (the list offers only tasks you see, §9) →
choose the phrasing:

| Choice | Meaning |
|---|---|
| *This one can't finish before the chosen task* | hard, this task depends |
| *The chosen task can't finish before this one* | hard, the other depends |
| *The chosen task's result feeds this one* | soft |
| *This one's result feeds the chosen task* | soft |

Circular hard links are rejected (with the generic *"That didn't work."* — the
message is not specific yet). Soft links prohibit nothing.

### Finish your part

**My part is done.** You stop being active and stay on as a **watcher** — so you
keep seeing what happens next without being counted among those working.

This does **not** complete the task and does not affect anyone else.

### Complete the task

**Complete the task** — a statement that the shared result exists. Any active
participant can do it.

- If other people are still active, **nothing happens to them**. They see it and
  decide for themselves: step out, or reopen.
- If a hard-linked prerequisite isn't finished, you'll get: *"Can't complete this
  yet: a task this one needs isn't finished."*

### Reopen

**Reopen…** appears on a completed task for anyone who was ever in it —
including people who have long since left. **A reason is mandatory.**

Reopening does **not** make you an active participant. If you're reopening
because you intend to work on it, press **Step in** afterwards.

---

## 8. The whole picture (`/overview`)

Every non-archived task **you see** — your personal cut of the system, not a
global view; §9 explains what "you see" means. Nobody, managers included, has
a view of everything.

**List** groups tasks by state, in a fixed order: **Stalled**, **Cooling down**,
**Gone cold**, **Moving**, **Completed**. Empty groups are hidden. Under stalled
tasks, the actual waits are printed with their ages — that is the point of
putting them first.

**Graph** shows tasks as nodes and links as arrows:

- *Solid arrow: can't finish before the task it points at* (hard)
- *Dashed arrow: points at the task whose result this one uses* (soft)

A link may point at a task outside your circle: the graph draws it as a dashed
node that says *outside your circle* — no title, no click. The connection is a
fact you may rely on; its content is not yours to see.

Unconnected tasks are listed separately under **Not linked yet**. There are no
people in the graph, and nothing is draggable — the layout is computed.

---

## 9. Who sees a task

Nowhere in Sponte is there a field saying who a task is shared with, and no
administrator hands out access. You see a task when the journal holds a fact
connecting you to it:

- you are in it or ever were — working, watching, or long since stepped out;
- you were invited — whatever you answered. Declining or passing the
  invitation on doesn't make you un-know the task;
- someone declared a wait naming you: *"waiting for you"* only works if you
  can see where.

No such fact — and for you the task does not exist: it is absent from your
board and your whole picture, its address answers exactly like a wrong one,
and a link to it from a task you do see shows only that *something* is there,
without the title.

What follows from this in practice:

- **Whoever was called, knows.** Visibility only grows; there is no
  un-inviting and no taking a task away from someone who has seen it. An
  invitation is a real act — the context field (*"Why this person?"*) is
  there to make it a considered one.
- **To narrow the circle, start a new task.** If a discussion needs fewer
  eyes than the current task has — carry it into a new task with the right
  people and link the two. That is the intended move, not a workaround; the
  old task keeps its circle, the new one starts with yours.
- **The circle is always on the page.** The task page shows everyone who sees
  the task — working, watching, left, and invited with their answers — so you
  can decide whether a narrower task is needed by looking, not guessing.
- **There is no "request access".** If you need into a task you cannot see,
  that conversation happens between people, the human way; what returns to
  the system is an invitation — one click for anyone already in the task.

---

## 10. Circles (`/circles`)

A circle is a voluntary gathering of people around one person — its **holder**.
Anyone can create one, for any real working relationship: a lead and their
team, a mentor and the mentored, someone covering for a colleague on leave.
There is no approval step, no administrator, and no requirement that circles
match any org chart.

### What being in a circle means

This is the part to read slowly, because **the consent you give is larger than
what works today.**

By accepting an invitation into a circle you allow its holder:

- **to see what you're busy with** — which tasks you are in and whether they
  are moving. Tasks the holder is not involved in appear to them as
  anonymous lines: a temperature, no titles, no content. This works today —
  see "What the holder sees" below;
- **to enter your tasks** — one act, with a mandatory stated reason. Every
  such entry is recorded in the task's history and visible to you and to
  everyone in the task. Entering opens the task to the holder the normal,
  irreversible way (§9). This works today too — see "Entering with a
  reason" below.

**Both work from the moment you agree** — and both were spelled out in the
consent dialog from the first day, before either existed, on purpose: if
membership had meant nothing at first and the mechanics switched on later
over existing memberships, your "yes" would have been given to something
smaller than what it ends up covering. Sponte does not do that. What you
agree to is what the feature is — no more.

One tail of the grant is irreversible and the dialog says so: leaving a
circle stops the seeing, but any task the holder already entered stays
visible to them — the same "whoever was called, knows" rule as everywhere
else (§9).

### What the holder sees

On the page of a circle you hold, under the roster: **What the circle is
busy with** — each member's tasks where they are *working* right now.
Watching doesn't count, completed tasks don't show; this is about current
occupation, nothing else.

Each line comes in one of two forms, decided by the ordinary visibility rule
(§9), which circles do not change:

- a task the holder is **also involved in** — the normal line: title, link,
  the picture;
- a task the holder is **not in** — an anonymous line: *"a task you're not
  in · moving · activity yesterday"*. Temperature and age, and that is all.
  No title, no names, no wait texts — a standing task shows as *standing*,
  never as *why*. The only thing on the line besides the temperature is the
  **Open to yourself…** button — the entry act described below. Two circle
  members inside the same hidden task produce two unconnected anonymous
  lines — the lines cannot be matched up, by design.

What this is **not**: it is not a report and not a rating. Members are listed
in name order, there are no totals, no sorting by "who has more cold tasks",
and no comparisons — Sponte's ban on per-person productivity tables applies
here literally. A member with nothing active gets a neutral *"isn't working
in any task right now"*, which is information, not a reproach.

Three things worth knowing from the member's side:

- **Looking leaves no trace.** The holder glancing at the lens creates no
  event, no history line, no involvement. (The *entry* into a task is the
  act that is recorded — the glance is not an act.)
- **You know who is looking.** Not from a notification — from the membership
  itself: every circle you are in is on your circles page, with its holder
  named. That list *is* the list of people holding this view over you.
- **Leaving turns it off.** Your lines disappear from the holder's lens the
  moment you leave the circle.

### Entering with a reason

An anonymous line can be opened. **Open to yourself…** on it starts the one
act the circle grants beyond looking: the holder opens a member's task to
themselves — no request, no approval, nobody waits — but with a trace that
cannot be avoided.

Before the act, a warning screen. It is the same for every task, on
purpose: a warning that behaved differently for different doors would
itself tell what is behind them. It says three things and asks one:

- you are opening a task you're not in, by right of your circle;
- the title and content become visible to you — for good; the act lands in
  the task's history with your reason, for everyone involved to read; you
  become a watcher;
- the reason. It is mandatory, and it is not a form field for the archive —
  it is the sentence the people in the task will actually read.

Confirming opens the task page. From the task's side the entry is an
ordinary history line: *"Maryna opened the task by right of the circle
“Sales”: needs a reconciliation"*. Whoever sees that circle sees its name
as a link; whoever doesn't sees the same line without the name — the usual
fact-without-a-title rule (§9). Nobody is interrupted: the entry arrives in
the daily digest, not in an email of its own — the trace is transparency,
not an alarm.

What the entry is — and is not:

- **It is watching.** You arrive as a watcher, like anyone else who sees
  the task. Intending to work in it is a second, separate act — **Step
  in** — as loud as anyone's.
- **It is ordinary involvement.** Monotonic like all involvement: the
  member leaving the circle afterwards, or leaving the task, changes
  nothing about what you already see. (This is the irreversible tail the
  consent dialog names.)
- **It is mechanical.** The right exists exactly when the lens shows you an
  anonymous line: a current member of your circle works in that open task
  and you are not in it. Several of your circles granting it at once make
  one right, not more; the act records all of them as its grounds.
- **It grants nothing else.** No special standing in the task, no way to
  repeat it (you are involved now — there is nothing left to open).

### How membership works

- **Only by invitation, only from the holder.** Nobody can put you in a
  circle, and — unlike task invitations — a circle invitation cannot be
  redirected: it is the holder's personal call. You **accept** (through the
  consent dialog), **decline**, or, later, **leave**.
- **Leaving works.** Task involvement is forever; circle membership is not.
  Leave, and the grant is over — this is the one place in Sponte where a
  connection is undone. (What stays: tasks already entered, and the fact you
  were once called.)
- **Declining and leaving are visible.** The holder sees the answer; both are
  normal outcomes, recorded like any other.
- **You can be called again** after declining or leaving — a new invitation
  with its own fate, through the same dialog.

### Who sees a circle

The same rule as tasks, turned on the circle itself: the circle is visible to
its holder, its members, and everyone who was ever invited — including those
who declined or left. They were called; they know it exists. To anyone else
the circle is indistinguishable from one that does not exist, and its address
answers like a wrong one.

The symmetry that matters: **a member sees the holder and the full roster
with every invitation's fate.** You always know who holds a circle you are
in — that is, who will be looking at your presence — and who else was called,
whatever they answered.

Being in a circle changes nothing about your tasks: no access appears, no
visibility flows, nothing is shared by membership itself. Task visibility
still comes only from task involvement (§9).

### The page

**Circles** (a button on your board) has three parts: invitations to you
(accept through the consent dialog, or decline), circles you hold (the
roster with fates, and inviting — one click on a name), and circles you are
in (the holder, the roster, and **Leave the circle**). Creating a circle is a
name and an optional description; the description is worth writing — it is
what people read before agreeing.

A circle's name links to its own page (`/circles/:id`): the roster with
every invitation's fate — and, for the holder only, the lens section
described above. To anyone not involved, that address answers like a wrong
one.

---

## 11. Notifications

One policy, no settings. The rule: **interrupt only for things that need you to
act; everything else waits for the morning.**

**Immediately, by email** (a sender runs every minute, so within about a minute):

- someone invited you into a task;
- someone asked you into a circle (§10);
- someone declared a wait naming *you*;
- a task you were ever active in was reopened.

**Once a day, at 08:00 in the server's time zone** (`INSTANCE_TIME_ZONE`, §4.2): *"What happened over the day"* —
**What moved:** (per task, the day's events in the same words as the
history), **No movement:** (tasks that went cooling or cold in the last day)
and, if you hold circles, **In your circles:** (who entered, declined or
left). One neutral subject for every recipient — watcher, circle holder or
both. If there's nothing to say, no email is sent. The hour is one for
everyone: an email has no browser to tell your time zone, so a team spread over
several zones gets the digest at 08:00 server time, not at 08:00 each.

Two limits worth knowing:

- The digest goes to **watchers** and **circle holders**. If you are active in
  a task, watch nothing and hold nothing, you get no digest at all.
- You never receive mail about your own actions.

There are no in-app notifications — no bell, no unread counter. The screen simply
stays current.

---

## 12. What Sponte does not have

Not oversights; either deliberate or out of scope for now:

- statuses, columns, workflows, drag and drop;
- assignment, mandatory participation, due dates on a task;
- priorities, tags, search, filters, @-mentions, avatars;
- file previews, thumbnails or in-browser viewing — a file is always
  downloaded, never rendered from the product's domain (a security
  boundary); no folders and no file area outside tasks;
- access lists, permission settings, privacy flags — who sees a task is
  derived from involvement (§9), never configured, and admins cannot override
  it;
- deleting a task (only complete and reopen);
- a way to leave a task entirely — "My part is done" always leaves you watching;
- time tracking in the interface (the underlying record exists but no form does);
- editing or hiding a history entry from the interface (history *displays*
  edits and redactions correctly, but the interface cannot create them);
- archiving from the interface;
- notification settings, timezone settings, themes on the working screens;
- any administration of circles — no dissolving, no transferring a circle to
  another holder, no removing a member (only the member leaves), no official
  "verified circle" badge yet. Open questions, deliberately unanswered until
  circles have been lived with.

---

## 13. Planned

Marked explicitly so nobody plans around a thing that does not exist yet.

- **Slack adapter** — the first integration after the MVP: the board in App Home,
  invitations as buttons in a message, "waiting for you" as a DM, the digest as
  a morning message. Integration events are recorded as coming from an
  integration, not from a person.
- **Addressing a wait to a circle** and the official circle badge — together,
  later: an unverified name must not gather visibility.
- **Time tracking in the UI** — an optional lightweight per-participant note. The
  event exists; the form does not.
- **Editing and redaction from the UI** — revising your own entry (with visible
  history) and hiding a secret or personal data (a different right, a different
  meaning).

The phase rule: no new concepts are added before a real group of users has
tested the ones that exist.

---

## 14. Message reference

What the system says to you, and what it means:

| Message | Meaning |
|---|---|
| *Someone just changed the task. Take a look and try again.* | Two people acted at once. Your screen has already reloaded; repeat the action. |
| *Can't complete this yet: a task this one needs isn't finished.* | A hard link. Complete the prerequisite first, or remove the link. |
| *You can't do this in the task right now.* | The action doesn't apply to your current role or the task's state. |
| *This invitation has already been answered.* | You answered it elsewhere, or it was redirected. |
| *The wait is already closed.* | Someone (or you, in another tab) already closed it. |
| *You're already working in this task.* / *You're already in this task.* | The action arrived twice — you're already in. |
| *That day is already behind — name one ahead.* | An estimate cannot point at a past date. |
| *The file is too big — the limit is 10 MB.* | The instance's size limit (10 MB unless set otherwise). Split it or shrink it. |
| *Your files already take 240.5 of 250 MB — remove some to attach more.* | Your files together reached your space. Remove ones that are no longer needed. |
| *The file is already gone.* | Someone (or you, in another tab) already removed it. |
| *There is no estimate to withdraw.* | Nothing to remove. |
| *That didn't work.* | The catch-all. Among other things, this is what a rejected circular hard link looks like. |
| *You can't do this in the circle right now.* | The action doesn't apply — e.g. leaving a circle you're not in, or opening a task the right doesn't cover. |
| *A reason is required.* | Opening a task by circle right never happens without one. |
| *Someone just changed the circle. Take a look and try again.* | Two people acted on the circle at once; repeat the action. |
| *This person is already in the circle.* / *This person already has an invitation to answer.* | Inviting them again would be noise. |
| *Reason — required* | Reopening always requires a reason. |
| *registration is closed: this address is not on the list* | The email isn't on the list of allowed addresses. |
| *Confirm it's you to continue.* | Settings need a login newer than 10 minutes. |

Some actions deliberately produce **no** confirmation message: commenting,
inviting, linking and unlinking, editing the title or description, giving an
estimate. The confirmation is the new line in "What happened" — the history is
the receipt.

---

## 15. Vocabulary

The interface never uses the words *event*, *dependency*, *participation*, or
*blocked*. The wording is chosen per language rather than translated literally,
so the same screen reads naturally in each.

| Concept | English | Русский | Українська |
|---|---|---|---|
| become active | Step in | Войти в задачу | Увійти в задачу |
| finish your own part | My part is done | Моя часть закончена | Моя частина закінчена |
| declare the shared result | Complete the task | Завершить задачу | Завершити задачу |
| everyone is waiting | waiting — reasons visible | стоит — причины видны | стоїть — причини видно |
| end your wait | Got it: … | Дождался: … | Дочекався: … |
| no events, no waits | cooling / cold | остывает / остыла | остигає / охолола |
| a task beyond your circle | a task you're not in / outside your circle | задача, к которой вы не причастны / вне вашего круга | задача, до якої ви не причетні / поза вашим колом |
| the circle entity (§10) | circle | круг | коло |
| the person a circle is around | holder / held by … | держит … | тримає … |
| accept a circle invitation | Agree and enter the circle | Согласиться и войти в круг | Погодитися й увійти в коло |
| end your membership | Leave the circle | Выйти из круга | Вийти з кола |
| the holder's view (§10) | What the circle is busy with | Чем занят круг | Чим зайняте коло |
| an anonymous lens line | a task you're not in · standing | задача, к которой вы не причастны · стоит | задача, до якої ви не причетні · стоїть |
| the entry act (§10) | Open to yourself | Открыть себе | Відкрити собі |
| the entry in history | opened the task by right of the circle “X”: … | открывает себе задачу по праву круга «X»: … | відкриває собі задачу за правом кола «X»: … |

The words *group*, *access*, *rights*, *member*, *permission*, *audit* never
appear on circle screens: a circle is spoken of as people around a person,
not as an access list, and the entry's trace is history, not an audit log.

---

*Concept and rationale: `docs/concept-v4.md`. Short version: `docs/sponte-brief.md`.*
