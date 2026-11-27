# Files in tasks — decision and semantics

*2026-08-19. Igor's decision; a deliberate extension of the concept made
before any real use — a recorded departure from the phase rule: exchanging
documents is a basic need of coordination; without it the material travels
outside the system (mail, messengers) and the picture in the journal grows
poorer. Implementation — task 021.*

## The idea

A file can be attached to a task; anyone who sees the task can download
it. A file is task material of the same genre as a comment: attached in
one's own name, visible to the involved, kept in the history.

## Semantics

- **The journal knows about the file but does not contain it.** The
  attachment event carries metadata (name, size, type, hash, storage
  key); the blob lives in storage next to it. An append-only journal is
  incompatible with binaries — in size and in meaning (a blob can be
  erased, an event cannot).
- **The right to attach is the right to comment:** a current
  participant, active or observer. A requester who observes attaches the
  source documents to their own request — the key scenario.
- **Anyone who sees the task can download** (former participants
  included — the file is part of the history they see). No public links:
  served only to an authorized viewer; a file of an invisible task is
  indistinguishable from a nonexistent one — the same pattern as
  `/tasks/:id`.
- **Removal: the fact stays, the blob is erased.** The person who
  attached a file can remove it — a removal event, the content becomes
  unavailable, the history keeps "there was a file (name)". The everyday
  case "attached the wrong thing" is solved by the person, without an
  administrator.
- **The redaction counterpart for files** works like `content_redacted`:
  it hides both the content and the name (a file name can itself be a
  leak: "offer_for_Ivanov.pdf"). Rights and meaning are those of
  `content_redacted` (the admin perimeter, legal grounds). Removal ≠
  redaction — the same pair as `content_revised` ≠ `content_redacted`.
- **There are no versions.** A new revision of a document is a new
  attachment; the journal is the version history.
- **Attaching is activity:** it moves `last_activity_at`, like a
  comment. In notifications it is not immediate; it goes into the daily
  digest in the ordinary way (one policy, no settings).

## Storage (decisions for the first deployment)

- The server's local disk, a directory **outside the release** (it
  survives a symlink deploy), behind an adapter module: moving to
  S3-compatible storage means replacing the adapter, not the semantics.
  The directory is part of the backup contour (see `deployment.md`).
- The size limit is an instance setting, `MAX_FILE_SIZE_MB`, 10 MB by
  default (task 039); exceeding it is a soft refusal in the product
  vocabulary.
- Served **as a download only** (`Content-Disposition: attachment`),
  never inline: user HTML/SVG rendered by the browser from the product's
  domain is XSS. A security boundary, not a UX choice.

## Boundaries — what is deliberately not done

- No previews, no thumbnails, no viewing in the browser — a file is
  downloaded.
- No virus scan (the first deployment was meant for one internal team;
  the trigger to revisit is any wider use), no restrictions on file
  types.
- No folders and no organization-wide "files section": a file lives only
  in a task. A file outside a task is not coordination.
- The vocabulary has no "attachment", "upload" or «вложение»
  (officialese) — just "file": attach / download / remove.

## Quota per person (task 039)

Igor's decision of 2026-11-27 reverses the earlier boundary "no quotas": 25 MB
per file without any total let one registered person fill the
instance's disk. Each person now has a quota, `USER_FILE_QUOTA_MB`,
250 MB by default. It counts the files the person attached themselves
and that are neither removed nor redacted, in every task, completed and
archived ones included; removing or redacting a file gives its space
back (the blob is erased). The check runs inside the journal
transaction, after the lock, so two attachments at once cannot both
slip under it; over the quota the attachment is refused softly
(`:file_quota_exceeded`) and the blob already stored is erased at once.
The person sees only the refusal phrase — how much their files take, of
what limit. The quota is about space, not people: there is no table of
who takes how much and no view for a manager. No instance-wide quota
and no per-task quotas.

## Open forks ⚠

- Showing files on board cards and in the digest — not in task 021; on
  request from real users (the same pattern as estimates).
- Virus scan — on any use wider than one trusted team. (Quotas: closed
  by task 039, see above.)
- An S3 adapter — with a second server or growing volumes.
