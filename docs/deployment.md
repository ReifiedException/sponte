# Deployment

How Sponte is installed on a single server: what the host needs, how a
deploy goes, what listens on the network, where the files live. This is
the only method that has been exercised — a demo instance was deployed
this way (it was removed in November 2026). Host names in the examples
are placeholders.

## What the host needs

- Debian 13; a deploy user `sponte` with the home directory
  `/home/sponte` (the paths in `infra/` assume it).
- PostgreSQL: a role and a database for the application; the connection
  string goes into `DATABASE_URL`.
- Erlang and Elixir through mise, from the repository's
  `.tool-versions` (the release is built on the host itself, see
  "Recorded deviations").
- A reverse proxy with TLS in front of the application:
  `infra/Caddyfile` — `reverse_proxy 127.0.0.1:4000`.
- A local mail server on `127.0.0.1:25`: the application hands mail to
  it without authentication or TLS (the prod block of
  `config/runtime.exs`). The sender address is `MAIL_FROM`.
- The firewall is nftables: only 22, 80 and 443 are open from outside.
- git, and mise for the user `sponte` at `~/.local/bin/mise`
  (`infra/deploy-remote.sh` puts that directory and the mise shims on
  its `PATH`). mise must be able to install the Erlang and Elixir
  versions from `.tool-versions`; where it builds Erlang from source,
  the host needs a C toolchain and Erlang's build dependencies.

No version numbers are repeated here on purpose: the runtime is whatever
`.tool-versions` pins, and the deploy runs `mise install` every time.
PostgreSQL 17 is the version the deployment was exercised with.

## First-time setup

The deploy script assumes the host is already prepared. These steps are
derived from the scripts in `infra/`; they were carried out once, on
Debian 13, for the demo instance. Run them from a checkout of the
repository on your development machine and on the host as marked.

1. **Host, as root.** Create the user `sponte` with the home directory
   `/home/sponte` and give your SSH key access to it. Install
   PostgreSQL, Caddy, a local mail server listening on `127.0.0.1:25`,
   git, and mise for `sponte`.
2. **Host, database.** Create a PostgreSQL role and a database for the
   application. The role needs to create the `citext` extension in that
   database (the first migration does it).
3. **Host, as `sponte`.** Create the bare repository the deploy pushes
   to: `git init --bare ~/sponte.git`.
4. **Host, as `sponte`.** Copy `infra/sponte.env.example` to
   `~/sponte.env`, mode `0600`, and fill it in: `DATABASE_URL`,
   `SECRET_KEY_BASE` (generate one with `mix phx.gen.secret` on your
   machine), `PHX_HOST`, `MAIL_FROM`, and who may register —
   `ALLOWED_EMAILS` or `ALLOWED_EMAIL_DOMAIN`; with both empty nobody
   can. The optional settings are listed in that file with their
   defaults.
5. **Host, as root.** Install the unit and the sudoers rule from your
   checkout:
   `cp infra/sponte.service /etc/systemd/system/ && systemctl daemon-reload && systemctl enable sponte`,
   then
   `cp infra/sudoers-sponte /etc/sudoers.d/sponte && chmod 0440 /etc/sudoers.d/sponte`.
6. **Host, as root.** Put `infra/Caddyfile` at `/etc/caddy/Caddyfile`
   with your own host name in place of the placeholder, and reload
   Caddy. Open only 22, 80 and 443 in nftables.
7. **Development machine.** Run the deploy described below. It needs
   mise at `~/.local/bin/mise` here too (or its path in `MISE`): the
   script audits dependencies on the pinned runtime before it pushes.
8. **Afterwards.** Open the site, register with an address from your
   list and follow the link from the email. If no email arrives,
   nobody can sign in: check the mail server first.

## Deploy (task 008)

One command from the development machine:
`SPONTE_HOST=sponte@<host> SPONTE_URL=https://<host> infra/deploy.sh`
(both variables are required; `--force` reactivates the same SHA). The
order: push HEAD to the bare repository `/home/sponte/sponte.git` →
checkout into `/home/sponte/build` → `infra/deploy-remote.sh`:
drift check → build → boot check → migrations → initialization of the
notification cursor → switching the `/home/sponte/current` symlink →
`systemctl restart sponte` → health check by `GET /version`; on failure
— automatic rollback to the previous release and a non-zero exit.
Releases live in `/home/sponte/releases/<git-sha>/`; exactly one
previous release is kept.

Files on the server (the authoritative copies are in the repository's
`infra/`, policy §9.2; the deploy warns about drift):

- `/etc/systemd/system/sponte.service` — the unit (enabled);
  `User=sponte`, `EnvironmentFile=/home/sponte/sponte.env`
- `/etc/sudoers.d/sponte` (0440, root only — drift is checked by hand):
  `sponte` may only `systemctl restart sponte.service`
- `/etc/caddy/Caddyfile`
- `/home/sponte/sponte.env` (0600, outside git): `DATABASE_URL`,
  `SECRET_KEY_BASE`, `PHX_HOST`, `PORT`, `PHX_SERVER`, `MAIL_FROM`,
  `LANG`/`LC_ALL` (policy §8.3), `STORAGE_ROOT` (task 021; default
  `/home/sponte/storage`), `INSTANCE_TIME_ZONE` (task 040; an IANA name,
  default `Etc/UTC`: the daily digest hour, dates in emails, the first
  render — people's pages follow their browser; an unknown name stops
  the node from starting), `MAX_FILE_SIZE_MB` and `USER_FILE_QUOTA_MB`
  (task 039; whole megabytes, defaults 10 and 250 — a malformed value
  stops the node from starting), `ALLOWED_EMAILS`/`ALLOWED_EMAIL_DOMAIN`
  (task 013; both empty — registration is closed), `INSTANCE_KIND`
  (task 026): `demo` puts a "demo data" note, in the person's
  language, after the date under the board and overview titles; on a
  working instance **do not set it** — only the date remains. An
  unknown value counts as unset, with a warning in the log at startup

## Network surface of the node (task 033)

**The application port.** The endpoint listens only on
`127.0.0.1:4000` (the prod block of `config/runtime.exs`,
`ip: {127, 0, 0, 1}`). Its clients are Caddy
(`reverse_proxy 127.0.0.1:4000`) and the health check in
`infra/deploy-remote.sh`. IPv4 specifically: they would not reach the
IPv6 loopback `::1`. nftables remains a second layer, not the only one.

**Client address for sign-in throttling (task 034).** The limits per
client address rely on `X-Forwarded-For` from the proxy on the same
host: when the peer is loopback, the application takes the last element
of that header (the one the proxy appended) and trusts nothing to its
left; when the peer is not loopback, the header is ignored. A proxy on
another host would make every client look like that host: they would all
share one counter, and any one of them could use up the email limit for
the whole instance, so nobody could get a sign-in link until the window
ran out. Keep the proxy on the node, or change `SponteWeb.ClientIP`. An
IPv6 client is counted by its /64 network.

**Erlang distribution is off:** `RELEASE_DISTRIBUTION=none` in
`rel/env.sh.eex` — the setting travels with the release and is not in
`sponte.env`. The node starts without `-sname`, does not start epmd
(4369) and does not open a distribution port. `-setcookie` stays on the
command line (the Elixir release script always passes it) — without
distribution the cookie is inert: the node does not listen on the
network, there is nowhere to present it.

- Unavailable: `bin/sponte remote`, `rpc`, `pid`, `stop` — they need to
  connect to a live node.
- Working: `bin/sponte start` and `bin/sponte eval` — the deploy's boot
  check, migrations and notification cursor rest on `eval`; the exit
  code is the same as with distribution (0; 1 on an exception; the
  argument of `System.halt/1`).
- Instead of a remote console: `bin/sponte eval '<expression>'` (a
  separate node with the release configuration, without access to the
  memory of the running one) and `journalctl -u sponte`.
- Stopping is by a systemd signal: the unit has no `ExecStop`,
  `KillSignal` is SIGTERM, the BEAM shuts down in order (it stops the
  applications; Oban waits for running jobs up to 15 s — the default
  `shutdown_grace_period`). The effective `TimeoutStopSec` is 90 s (the
  systemd default, the unit does not set it), then SIGKILL. Measured
  locally without load — about 1.1 s.

**To turn it back on** — remove the line
`export RELEASE_DISTRIBUTION=none` from `rel/env.sh.eex` (an environment
variable will not override it: env.sh exports the value
unconditionally) and return
`ExecStop=/home/sponte/current/bin/sponte stop` to the unit. For a
cluster this is not enough: a permanent shared cookie (now it is new in
every release), long names (`RELEASE_DISTRIBUTION=name`,
`RELEASE_NODE=sponte@<host>`), a fixed port range
(`inet_dist_listen_min/max`) with an nftables rule between the nodes
only, and encryption of traffic between nodes (`-proto_dist inet_tls`).

**Checking on the server** (after updating the unit and deploying):

```sh
ss -ltnp | grep -E 'beam|epmd|:4000|:4369'
# expected: only 127.0.0.1:4000 owned by beam; no epmd lines and no other beam ports
pkill -u sponte epmd   # if epmd is left over from earlier runs (it lives as a separate daemon), then repeat
tr "\0" "\n" < /proc/$(pgrep -u sponte -f beam.smp | head -1)/cmdline | grep -E '^-s?name$'
# expected: empty. -setcookie stays on the command line: the Elixir release
# script always passes it; without distribution the cookie is inert — the
# node does not listen on the network, there is nowhere to present it
journalctl -u sponte --since '-15 min' | grep 'Invalid challenge reply'
# expected: empty
```

Then `/version`, sign-in, the board. The deploy does not update the unit
(sudoers allows only `systemctl restart`): as root,
`cp /home/sponte/build/infra/sponte.service /etc/systemd/system/ &&
systemctl daemon-reload`.

## File storage (task 021)

The blobs of attached files live in `/home/sponte/storage` (env
`STORAGE_ROOT`, read in `runtime.exs`; the directory is created when the
application starts). The directory is **outside the release** — it
survives the switching of symlinks; the owner is `sponte:sponte`.

**The backup contour:** a backup of the server must include both the
database (the journal holds the file metadata) and this directory (the
blobs themselves) as a consistent pair: a journal without blobs means
events about files that cannot be downloaded. A database snapshot taken
before the directory snapshot is safe (an extra orphan blob is
acceptable by construction); the other order is not.

## Recorded deviations

- **The release is built on the production host** (a violation of
  policy §9.1, "build once; ship an artifact"): `deploy-remote.sh`
  builds the release in `/home/sponte/build` on the server itself.
  Igor's decision, 2026-08-13 (task 008). Owner: Igor. The review
  trigger used to be the end of the pilot; the pilot was cancelled
  (November 2026) and no new trigger has been set. The candidate
  replacement is a CI build. The boot check, the rollback and the
  keeping of the previous release are all preserved.
