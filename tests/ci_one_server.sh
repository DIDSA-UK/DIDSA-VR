#!/usr/bin/env bash
# The one-server stack (DIDSA-CAD docs/one-server-scope.md): starts DIDSA-CAD's `docker compose` with storage and live sessions on and throwaway keys, runs
# tests/e2e_one_server.gd against it, and stops it. Twice when ONE_SERVER_OWN_STORE_KEY=1: the second run gives the store a key of its own.
# Usage (from the project root, Docker running):  GODOT=/path/to/godot CAD_DIR=/path/to/DIDSA-CAD tests/ci_one_server.sh
# Output: one_server.log. Publishes ports 8000, 8100 to 8300 while it runs, so nothing else may hold them.
set -u
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot}"
CAD_DIR="${CAD_DIR:-$(cd .. && pwd)/DIDSA-CAD}"
LOG="${RUN_LOG:-one_server.log}"
[ -f "$CAD_DIR/docker-compose.example.yml" ] || { echo "no $CAD_DIR/docker-compose.example.yml (set CAD_DIR)"; exit 1; }
WORK="$(mktemp -d)"
KEY="one-server-throwaway-key"
cat > "$WORK/env" <<ENV
CAD_API_KEY=$KEY
DIDSA_STORAGE=on
DIDSA_SESSIONS=on
COMPOSE_PROFILES=storage-on,sessions-on
WITH_SLICER=0
PROJECT_STORE_ROOT=$WORK/store
ENV
# Compose takes a variable set in this shell over the env file (CI sets CAD_API_KEY for its other job), so set or clear every one the stack reads.
export CAD_API_KEY="$KEY" DIDSA_STORAGE=on DIDSA_SESSIONS=on COMPOSE_PROFILES=storage-on,sessions-on WITH_SLICER=0 PROJECT_STORE_ROOT="$WORK/store"
unset DIDSA_BROWSER BROWSER_RELAY_API_KEY SESSION_HUB_API_KEY PROJECT_STORE_URL SESSION_HUB_URL SESSION_HUB_PUBLIC_URL
compose() { docker compose -p didsa-vr-one-server --env-file "$WORK/env" -f "$CAD_DIR/docker-compose.example.yml" ${COMPOSE_EXTRA:+-f "$COMPOSE_EXTRA"} "$@"; }
cleanup() { compose logs --no-color > one_server_stack.log 2>&1; compose down -v > /dev/null 2>&1; rm -rf "$WORK" 2>/dev/null; }
trap cleanup EXIT
# A private address of this machine (the Docker bridge's): a pairing code may not name localhost.
HOST="${ONE_SERVER_HOST:-$(ip -4 -o addr show docker0 2>/dev/null | awk '{split($4, a, "/"); print a[1]; exit}')}"
HOST="${HOST:-$(docker network inspect bridge -f '{{(index .IPAM.Config 0).Gateway}}')}"
echo "one server at http://$HOST:8000"
export DIDSA_ONE_SERVER_URL="http://$HOST:8000" DIDSA_ONE_SERVER_KEY="$KEY"
"$GODOT" --headless --path . --import > /dev/null 2>&1

: > "$LOG"
fail=0
code_of() { curl -s --noproxy '*' --max-time 5 -o /dev/null -w '%{http_code}' -H "X-API-Key: $2" "$DIDSA_ONE_SERVER_URL$1"; }
why_not_up() { # $1 = the store's key: what a run that never started needs to be understood (the uploaded logs are not always reachable)
  echo "the stack did not come up: /health $(code_of /health "$KEY"), /store/health $(code_of /store/health "$1"), /sessions/health $(code_of /sessions/health "$KEY")"
  curl -sS --noproxy '*' --max-time 5 -o /dev/null "$DIDSA_ONE_SERVER_URL/health"
  compose ps -a
  compose logs --no-color --tail 30
}
run_once() { # $1 = the store's own key, or "" for the server's
  PROJECT_STORE_API_KEY="$1" compose up -d ${COMPOSE_BUILD---build} || return 1
  for i in $(seq 1 90); do
    curl -sf --noproxy '*' -o /dev/null -H "X-API-Key: $KEY" "$DIDSA_ONE_SERVER_URL/health" \
      && curl -sf --noproxy '*' -o /dev/null -H "X-API-Key: ${1:-$KEY}" "$DIDSA_ONE_SERVER_URL/store/health" \
      && curl -sf --noproxy '*' -o /dev/null -H "X-API-Key: $KEY" "$DIDSA_ONE_SERVER_URL/sessions/health" && break
    sleep 2
    [ "$i" = 90 ] && { why_not_up "${1:-$KEY}"; return 1; }
  done
  echo "== e2e_one_server" | tee -a "$LOG"
  DIDSA_ONE_SERVER_STORE_KEY="$1" timeout 400 "$GODOT" --headless --path . --script res://tests/e2e_one_server.gd > "$WORK/out.log" 2>&1
  local rc=$?
  grep -E "SMOKE" "$WORK/out.log" | tee -a "$LOG"
  if [ "$rc" != 0 ] || grep -qE "SCRIPT ERROR|Parse Error" "$WORK/out.log" || ! grep -q "^SMOKE PASSED" "$WORK/out.log"; then
    echo "FAIL e2e_one_server (exit $rc)" | tee -a "$LOG"; tail -n 40 "$WORK/out.log" | tee -a "$LOG"; return 1
  fi
}
run_once "" || fail=1
if [ "${ONE_SERVER_OWN_STORE_KEY:-}" = 1 ]; then run_once "own-store-throwaway-key" || fail=1; fi
python3 -I tests/check_smoke.py "$LOG" --fail-on-skipped
check=$?
[ "$fail" = 0 ] && [ "$check" = 0 ]
