#!/usr/bin/env bash
# Regenerates the README screenshots (task 042): docs/images/*.png.
#
# Its own database (sponte_shots, rebuilt every run) and its own port
# (SHOTS_PORT, 4020 by default): sponte_dev and port 4000 are never
# touched. Starts the screenshot server, shoots, stops the server.
# Needs PostgreSQL running, the project's Elixir dependencies, and
# Node — see tools/screenshots/README.md.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DIR="$ROOT/tools/screenshots"
PORT="${SHOTS_PORT:-4020}"
WORK="$(mktemp -d)"
SERVER_PID=""

cleanup() {
  if [[ -n "$SERVER_PID" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

listening() { lsof -iTCP:"$PORT" -sTCP:LISTEN -t >/dev/null 2>&1; }

if listening; then
  echo "port $PORT is busy — set SHOTS_PORT to a free one" >&2
  exit 1
fi

cd "$ROOT"

echo "==> Playwright"
(cd "$DIR" && npm ci --no-audit --no-fund --silent && npx playwright install chromium)

echo "==> assets"
mix assets.build

echo "==> screenshot server on port $PORT (database sponte_shots)"
SHOTS_OUT_JSON="$WORK/worlds.json" PORT="$PORT" PHX_SERVER=true \
  mix run --no-start "$DIR/server.exs" >"$WORK/server.log" 2>&1 &
SERVER_PID=$!

for _ in $(seq 1 180); do
  if [[ -s "$WORK/worlds.json" ]] && listening; then break; fi
  if ! kill -0 "$SERVER_PID" 2>/dev/null; then
    echo "the screenshot server stopped:" >&2
    cat "$WORK/server.log" >&2
    exit 1
  fi
  sleep 1
done

if ! [[ -s "$WORK/worlds.json" ]] || ! listening; then
  echo "the screenshot server did not get ready in 3 minutes:" >&2
  cat "$WORK/server.log" >&2
  exit 1
fi

echo "==> shooting"
mkdir -p "$ROOT/docs/images"
(cd "$DIR" &&
  SHOTS_BASE="http://127.0.0.1:$PORT" \
    SHOTS_IN_JSON="$WORK/worlds.json" \
    SHOTS_OUT_DIR="$ROOT/docs/images" \
    node shoot.mjs)

echo "==> stopping the server"
kill "$SERVER_PID"
wait "$SERVER_PID" 2>/dev/null || true
SERVER_PID=""

if listening; then
  echo "port $PORT is still taken after the server stopped" >&2
  exit 1
fi

echo "done: docs/images/{board-en,task-en,graph-en,board-uk,board-ru}.png"
