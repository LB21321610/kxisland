#!/bin/bash
# Checks that Claude hooks fail open when the app is not listening.
# usage: failopen.sh [quit|stale|midwait]
#   quit    (default) app must already be quit; every hook event must exit 0 fast with no decision
#   stale   leaves a socket file with no listener at the bridge path, then runs "quit" checks
#   midwait app must be running; a PermissionRequest waits, then the app is quit
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BUNDLE_HOOK="${KX_APP:-$ROOT/build/DerivedData/Build/Products/Debug/Boring Notch.app}/Contents/Helpers/OpenIslandHooks"
INSTALLED_HOOK="$HOME/Library/Application Support/OpenIsland/bin/OpenIslandHooks"
SOCK="$HOME/Library/Application Support/OpenIsland/bridge.sock"
DIR="${KX_DEV_DIR:-$(cd "$(dirname "$0")" && pwd)/.out}"; mkdir -p "$DIR/claude-test"
CWD="$DIR/claude-test"
SID="kxfailopen-$(uuidgen)"
fail=0

app_running() { pgrep -f "Boring Notch.app/Contents/MacOS/Boring Notch" >/dev/null; }

payload() {
  local base="\"session_id\":\"$SID\",\"transcript_path\":\"/tmp/none.jsonl\",\"cwd\":\"$CWD\",\"hook_event_name\":\"$1\""
  case "$1" in
    SessionStart) echo "{$base,\"source\":\"startup\"}";;
    UserPromptSubmit) echo "{$base,\"prompt\":\"fail open test\"}";;
    PreToolUse|PostToolUse) echo "{$base,\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"true\"}}";;
    PermissionRequest) echo "{$base,\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"touch failopen.txt\",\"description\":\"x\"},\"permission_suggestions\":[]}";;
    AskQuestion) echo "{\"session_id\":\"$SID\",\"transcript_path\":\"/tmp/none.jsonl\",\"cwd\":\"$CWD\",\"hook_event_name\":\"PermissionRequest\",\"tool_name\":\"AskUserQuestion\",\"tool_input\":{\"questions\":[{\"question\":\"Q?\",\"header\":\"Q\",\"multiSelect\":false,\"options\":[{\"label\":\"A\",\"description\":\"a\"}]}]}}";;
    Stop) echo "{$base,\"last_assistant_message\":\"done\"}";;
    SessionEnd) echo "{$base,\"reason\":\"exit\"}";;
  esac
}

run_one() { # hook event
  local hook="$1" ev="$2" out t0 t1 code
  t0=$(perl -MTime::HiRes=time -e 'printf "%.3f", time')
  out=$(payload "$ev" | "$hook" --source claude 2>/dev/null); code=$?
  t1=$(perl -MTime::HiRes=time -e 'printf "%.3f", time')
  local ms; ms=$(perl -e "printf '%d', ($t1-$t0)*1000")
  local verdict=PASS
  if [ $code -ne 0 ] || [ -n "$out" ] || [ "$ms" -gt 2000 ]; then verdict=FAIL; fail=1; fi
  printf '%-5s %-10s %-18s exit=%d %5dms stdout=%q\n' "$verdict" "$3" "$ev" "$code" "$ms" "$out"
}

check_quit() {
  if app_running; then echo "app is running; quit it first"; exit 2; fi
  echo "socket file exists: $([ -e "$SOCK" ] && echo yes || echo no)"
  for spec in "bundle:$BUNDLE_HOOK" "installed:$INSTALLED_HOOK"; do
    local name="${spec%%:*}" hook="${spec#*:}"
    if [ ! -x "$hook" ]; then echo "SKIP  $name (missing $hook)"; continue; fi
    for ev in SessionStart UserPromptSubmit PreToolUse PermissionRequest AskQuestion PostToolUse Stop SessionEnd; do
      run_one "$hook" "$ev" "$name"
    done
  done
}

case "${1:-quit}" in
  quit) check_quit;;
  stale)
    if app_running; then echo "app is running; quit it first"; exit 2; fi
    rm -f "$SOCK"
    /usr/bin/python3 -I -c 'import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); s.close()' "$SOCK"
    echo "created stale socket (no listener)"
    check_quit
    rm -f "$SOCK"
    ;;
  midwait)
    if ! app_running; then echo "app is not running; start it first"; exit 2; fi
    payload PermissionRequest | "$BUNDLE_HOOK" --source claude > "$DIR/failopen-midwait.out" 2>/dev/null &
    HPID=$!
    sleep "${HOLD:-3}"
    if ! kill -0 $HPID 2>/dev/null; then echo "FAIL  hook exited before the app quit"; fail=1; fi
    t0=$(date +%s)
    osascript -e 'tell application id "theboringteam.boringnotch" to quit'
    wait $HPID; code=$?
    out=$(cat "$DIR/failopen-midwait.out")
    secs=$(( $(date +%s) - t0 ))
    verdict=PASS
    if [ $code -ne 0 ] || [ -n "$out" ] || [ $secs -gt 5 ]; then verdict=FAIL; fail=1; fi
    printf '%-5s midwait PermissionRequest exit=%d after-quit=%ds stdout=%q\n' "$verdict" "$code" "$secs" "$out"
    ;;
esac
exit $fail
