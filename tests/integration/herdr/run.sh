#!/usr/bin/env bash
# Real-terminal integration tests: each scenario runs Neovim in a pane of an
# isolated, headless herdr session (a full terminal emulator with Kitty
# graphics), then the visible screen is read back as ANSI and checked.
#
#   tests/integration/herdr/run.sh [scenario ...]
#
# Env: NVIM (default nvim), HERDR (default herdr), PURRVIEW_IT_KEEP=1 keeps
# the session for inspection, PURRVIEW_IT_TIMEOUT (seconds, default 20).
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
HERE="$ROOT/tests/integration/herdr"
NVIM=${NVIM:-nvim}
HERDR=${HERDR:-herdr}
SESSION="purrview-it-$$"
OUT="$ROOT/tests/.out/herdr"
TIMEOUT=${PURRVIEW_IT_TIMEOUT:-20}
export PURRVIEW_IT_TMUX_SOCKET="purrview-it-$$"

command -v "$HERDR" >/dev/null || { echo "herdr not found (install: https://herdr.dev)"; exit 2; }

rm -rf "$OUT"
mkdir -p "$OUT"

# herdr against the isolated session only: drop the caller's pane context so
# nothing here can touch the session this script runs in.
h() {
  env -u HERDR_ENV -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID \
    -u HERDR_SOCKET_PATH -u HERDR_SESSION \
    HERDR_CONFIG_PATH="$OUT/herdr.toml" "$HERDR" --session "$SESSION" "$@"
}

kill_tmux() {
  tmux -L "$PURRVIEW_IT_TMUX_SOCKET-$1" kill-server >/dev/null 2>&1 || true
}

server_pid=""

cleanup() {
  for f in "$HERE"/scenarios/*.lua; do kill_tmux "$(basename "$f" .lua)"; done
  if [ "${PURRVIEW_IT_KEEP:-}" = 1 ]; then
    echo "kept herdr session $SESSION"
    return
  fi
  h server stop >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    h session list 2>/dev/null | grep -q "^$SESSION .*running" || break
    sleep 0.3
  done
  # A server that ignored the stop request.
  [ -n "$server_pid" ] && kill "$server_pid" >/dev/null 2>&1 || true
  h session delete "$SESSION" >/dev/null 2>&1 || true
}
trap cleanup EXIT
# Interrupted: stop here (cleanup runs on EXIT) instead of moving on to the
# next scenario with the server already gone.
trap 'exit 130' INT TERM

cat >"$OUT/herdr.toml" <<TOML
[server]
headless_cols = 120
headless_rows = 40
TOML

h server >"$OUT/server.log" 2>&1 &
server_pid=$!
for _ in $(seq 1 50); do
  h workspace list >/dev/null 2>&1 && break
  sleep 0.1
done
h workspace list >/dev/null 2>&1 || { echo "herdr server did not start"; cat "$OUT/server.log"; exit 1; }

lib() { "$NVIM" --clean --headless -l "$HERE/lib.lua" "$@"; }

if [ $# -gt 0 ]; then
  scenarios=("$@")
else
  scenarios=()
  for f in "$HERE"/scenarios/*.lua; do scenarios+=("$(basename "$f" .lua)"); done
fi

pass=0
fail=0
failed=()
for name in "${scenarios[@]}"; do
  ws_json=$(h workspace create --cwd "$ROOT" --label "$name" --no-focus)
  ws=$(printf '%s' "$ws_json" | sed -n 's/.*"workspace":{[^}]*"workspace_id":"\([^"]*\)".*/\1/p')
  pane=$(printf '%s' "$ws_json" | sed -n 's/.*"root_pane":{[^}]*"pane_id":"\([^"]*\)".*/\1/p')
  cmd=$(lib command "$name" "$OUT")
  h pane run "$pane" "$cmd" >/dev/null

  ready=0
  for _ in $(seq 1 $((TIMEOUT * 10))); do
    if [ -e "$OUT/$name.ready" ]; then ready=1; break; fi
    sleep 0.1
  done
  # herdr can miss tmux's first full redraw after attach: ask tmux to
  # repaint its client before reading (a no-op without a tmux server).
  for tty in $(tmux -L "$PURRVIEW_IT_TMUX_SOCKET-$name" list-clients -F '#{client_tty}' 2>/dev/null); do
    tmux -L "$PURRVIEW_IT_TMUX_SOCKET-$name" refresh-client -t "$tty" >/dev/null 2>&1 || true
  done
  sleep 0.3 # let the last frame reach the emulator
  h pane read "$pane" --source visible --format ansi >"$OUT/$name.ansi" 2>/dev/null || true
  h pane read "$pane" --source visible >"$OUT/$name.txt" 2>/dev/null || true

  if [ $ready = 1 ] && lib check "$name" "$OUT"; then
    echo "ok   $name"
    pass=$((pass + 1))
  else
    [ $ready = 1 ] || echo "     $name: no ready marker after ${TIMEOUT}s (see $OUT/$name.txt)"
    echo "FAIL $name"
    fail=$((fail + 1))
    failed+=("$name")
  fi
  if [ "${PURRVIEW_IT_KEEP:-}" != 1 ]; then
    h workspace close "$ws" >/dev/null 2>&1 || true
    kill_tmux "$name"
  fi
done

echo "herdr integration: $pass passed, $fail failed"
[ $fail = 0 ] || { printf '  %s\n' "${failed[@]}"; exit 1; }
