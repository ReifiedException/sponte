#!/usr/bin/env bash
# Server-side half of the deploy, invoked by infra/deploy.sh with the
# target commit already checked out in ~/build. Order (policy §9.1):
# drift check -> build -> boot-check -> migrations -> cursor guard ->
# symlink switch -> restart -> health-check; a failed health-check
# rolls back to the previous release and exits non-zero.
set -euo pipefail

SHA=${1:?usage: deploy-remote.sh <git-sha>}
RELEASES="$HOME/releases"
RELEASE="$RELEASES/$SHA"
CURRENT="$HOME/current"
ENV_FILE="$HOME/sponte.env"

export LANG=C.UTF-8 LC_ALL=C.UTF-8
export MIX_ENV=prod GIT_SHA="$SHA" BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
# The toolchain resolves through mise shims reading .tool-versions
# (§8.1.3); ~/.local/bin holds the mise binary itself. Non-interactive
# ssh does not source the profile, so the PATH is set here.
export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$PATH"

cd "$HOME/build"

# -- Infrastructure drift (§9.2): the repository copy is authoritative.
# /etc/sudoers.d/sponte is root-readable only and is checked by hand.
drift() {
  if [ -r "$2" ]; then
    diff -q "$1" "$2" >/dev/null || echo "warning: $2 diverges from repo $1" >&2
  else
    echo "warning: $2 is missing or unreadable" >&2
  fi
}
drift infra/sponte.service /etc/systemd/system/sponte.service
drift infra/Caddyfile /etc/caddy/Caddyfile

# -- Build (recorded deviation from §9.1: built on the host).
mise install
# Every deploy, not only on first install: after a runtime change the
# old Hex archive still answers `mix hex.info`, while rebar3 lives in a
# per-version directory (~/.mix/elixir/<elixir>-otp-<otp>/) and is
# missing for the new one (§8.1, task 032). Both commands are idempotent.
mix local.hex --force
mix local.rebar --force
mix deps.get --only prod
mix assets.deploy
mix release --overwrite --path "$RELEASE"

# -- Exercise the new artifact before anything destructive (§9.1),
# then migrate and guard the notifications cursor (follow-up #9).
set -a
. "$ENV_FILE"
set +a
"$RELEASE/bin/sponte" eval "Sponte.Release.boot_check()"
"$RELEASE/bin/sponte" eval "Sponte.Release.migrate()"
"$RELEASE/bin/sponte" eval "Sponte.Release.init_notification_cursor()"

# -- Activate.
PREV=$(readlink "$CURRENT" 2>/dev/null || true)
ln -sfn "$RELEASE" "$CURRENT"
sudo /usr/bin/systemctl restart sponte.service

# The running node must report the deployed sha — "active" alone
# proves nothing (§8.2).
health() {
  for _ in $(seq 1 30); do
    if curl -fsS --max-time 2 "http://127.0.0.1:${PORT:-4000}/version" 2>/dev/null |
      grep -q "\"git_sha\":\"$1\""; then
      return 0
    fi
    sleep 1
  done
  return 1
}

if ! health "$SHA"; then
  echo "deploy-remote: health-check FAILED for $SHA" >&2
  if [ -n "$PREV" ] && [ "$PREV" != "$RELEASE" ] && [ -d "$PREV" ]; then
    echo "deploy-remote: rolling back to $PREV" >&2
    ln -sfn "$PREV" "$CURRENT"
    sudo /usr/bin/systemctl restart sponte.service
    if health "$(basename "$PREV")"; then
      echo "deploy-remote: rollback healthy" >&2
    else
      echo "deploy-remote: rollback NOT healthy — intervene manually" >&2
    fi
  fi
  exit 1
fi
echo "deploy-remote: healthy at $SHA"

# -- Retain exactly one previous release (§9.1).
for dir in "$RELEASES"/*/; do
  dir=${dir%/}
  case "$dir" in
  "$RELEASE" | "$PREV") ;;
  *) rm -rf "$dir" ;;
  esac
done
