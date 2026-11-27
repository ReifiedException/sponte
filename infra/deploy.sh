#!/usr/bin/env bash
# One-command deploy to the server (task 008), run from the
# development machine: push HEAD to the server's bare repo, build and
# activate there, then verify through the public edge.
#
# The build runs ON the server — a recorded deviation from policy §9.1
# (owner: Igor; see "Recorded deviations" in docs/deployment.md).
#
# Usage: SPONTE_HOST=user@host SPONTE_URL=https://host infra/deploy.sh [--force]
#   Both variables are required; there is no default server.
#   --force  redeploy even if the server already runs this commit
set -euo pipefail

HOST=${SPONTE_HOST:?set SPONTE_HOST, e.g. sponte@sponte.example.com}
URL=${SPONTE_URL:?set SPONTE_URL, e.g. https://sponte.example.com}
SHA=$(git rev-parse HEAD)
FORCE=${1:-}

# The system curl: the MacPorts one on the dev machine cannot connect.
CURL=curl
[ -x /usr/bin/curl ] && CURL=/usr/bin/curl

if ! git diff-index --quiet HEAD --; then
  echo "warning: working tree is dirty — deploying committed HEAD $SHA anyway" >&2
fi

# Same-SHA redeploy is a no-op with zero downtime, but only when the
# service is demonstrably serving that sha right now.
if [ "$FORCE" != "--force" ] &&
  "$CURL" -fsS --max-time 5 "$URL/version" 2>/dev/null | grep -q "\"git_sha\":\"$SHA\""; then
  echo "no-op: $URL already serves $SHA"
  exit 0
fi

# Dependency advisories (task 029): network-heavy, so here rather than
# in every precommit. On the runtime pinned in .tool-versions; a failed
# advisory sync fails the deploy.
MISE=${MISE:-$HOME/.local/bin/mise}
echo "deploy: auditing dependencies"
(
  cd "$(git rev-parse --show-toplevel)"
  PATH="$("$MISE" where elixir)/bin:$("$MISE" where erlang)/bin:$PATH" mix deploy.audit
)

echo "deploy: pushing $SHA to $HOST"
git push -q --force "$HOST:sponte.git" "$SHA:refs/heads/deploy"

ssh "$HOST" "set -euo pipefail
  if [ ! -e \"\$HOME/build/.git\" ]; then git clone -q \"\$HOME/sponte.git\" \"\$HOME/build\"; fi
  git -C \"\$HOME/build\" fetch -q origin
  git -C \"\$HOME/build\" checkout -qf $SHA
  exec \"\$HOME/build/infra/deploy-remote.sh\" $SHA"

# Verify what is actually running, through the public edge (§9.1).
# A few attempts: a transient network failure here must not read as a
# failed deploy after the server-side health-check already passed.
for _ in 1 2 3 4 5; do
  live=$("$CURL" -fsS --max-time 10 "$URL/version" 2>/dev/null) && break
  sleep 2
done
echo "deploy: $URL/version -> ${live:-no response}"
echo "${live:-}" | grep -q "\"git_sha\":\"$SHA\"" || {
  echo "deploy: FAILED — the edge does not report $SHA" >&2
  exit 1
}
echo "deploy: ok — $SHA is live"
