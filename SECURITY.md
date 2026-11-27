# Security

## Reporting a vulnerability

Write to **me@ikarpov.com**. Please do not open a public issue for
something exploitable. Say what you found, where, and how to reproduce
it. I will answer, and I will credit you in the fix unless you ask me
not to.

There are no versioned releases. Fixes go to `main`; that is the only
supported line.

## What is checked

Every commit passes `mix precommit` — the gates are listed in
`README.md`: compiler warnings as errors, Sobelow at threshold Low,
Credo, Dialyzer, a strict audit of retired packages and advisories,
the tests. Exceptions are point exceptions with a reason, an owner and
a review date that the build enforces.

That is a description of practice, not a claim that the code is free
of vulnerabilities. Sponte has had no independent security audit.

## Known limitations

These are known and not fixed. If you run Sponte for other people,
account for them.

- **Sign-in throttling lives in one node's memory.** The application
  limits its unauthenticated doors itself, whatever proxy is in front:
  failed password sign-ins — 5 per email address and 20 per client
  address in 15 minutes; emails sent to an address (sign-in link and
  registration confirmation, one shared limit) — 3 per email address in
  15 minutes and 30 per client address in 60 minutes. The limit is
  checked before the database and before the password hash; a throttled
  request gets the same answer as an ordinary one (a wrong password, or
  "the link is on its way") and the email is simply not sent. The
  instance owner can change the limits (`THROTTLE_*` in
  `infra/sponte.env.example`) but not switch them off. The counters are
  in memory and per node: a restart clears them, and a cluster would
  count on each node separately. The client address comes from
  `X-Forwarded-For` as set by a proxy on the same host
  (`docs/deployment.md`); an IPv6 client is counted by its /64 network.
  If the proxy is not on the same host, all clients share one counter,
  and anyone can use up the email limit for the whole instance. A
  throttled key logs one warning per window, with the client address
  and never the email address. Sign-in by emailed link is the default; a
  password exists only if the person has set one.
- **Uploaded files are not scanned.** There is no virus scan and no
  restriction on file types. Size is limited per file and per person —
  10 MB and 250 MB by default, set by the instance owner
  (`MAX_FILE_SIZE_MB`, `USER_FILE_QUOTA_MB`). Files are served as
  downloads only, never inline.
- **Registration is closed unless you open it.** With `ALLOWED_EMAILS`
  and `ALLOWED_EMAIL_DOMAIN` both empty nobody can register. Whoever is
  on the list sees only the tasks they are involved in, but the list
  itself is your perimeter.
- **Single node only.** Erlang distribution is off and the application
  listens on the loopback interface. Clustering needs the changes
  described in `docs/deployment.md`.
