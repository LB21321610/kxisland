#!/bin/bash
# usage: hooktest.sh <scenario: approve|approvealways|deny|answer>
# SUGGEST=<json array> sets permission_suggestions (Claude Code's "don't ask again" options).
set -u
HOOK="${KX_APP:-$(cd "$(dirname "$0")/../.." && pwd)/build/DerivedData/Build/Products/Debug/Boring Notch.app}/Contents/Helpers/OpenIslandHooks"
DIR="${KX_DEV_DIR:-$(cd "$(dirname "$0")" && pwd)/.out}"; mkdir -p "$DIR/claude-test"
SID="kxtest-$(uuidgen)"
CWD="$DIR/claude-test"
send() { printf '%s' "$1" | "$HOOK" --source claude; }
send "{\"session_id\":\"$SID\",\"transcript_path\":\"/tmp/none.jsonl\",\"cwd\":\"$CWD\",\"hook_event_name\":\"SessionStart\",\"source\":\"startup\"}" >/dev/null
send "{\"session_id\":\"$SID\",\"transcript_path\":\"/tmp/none.jsonl\",\"cwd\":\"$CWD\",\"hook_event_name\":\"UserPromptSubmit\",\"prompt\":\"test $1\"}" >/dev/null
case "$1" in
  answer)
    PAYLOAD="{\"session_id\":\"$SID\",\"transcript_path\":\"/tmp/none.jsonl\",\"cwd\":\"$CWD\",\"hook_event_name\":\"PermissionRequest\",\"tool_name\":\"AskUserQuestion\",\"tool_input\":{\"questions\":[{\"question\":\"Which colour?\",\"header\":\"Colour\",\"multiSelect\":false,\"options\":[{\"label\":\"Red\",\"description\":\"warm\"},{\"label\":\"Blue\",\"description\":\"cool\"}]}]}}" ;;
  *)
    PAYLOAD="{\"session_id\":\"$SID\",\"transcript_path\":\"/tmp/none.jsonl\",\"cwd\":\"$CWD\",\"hook_event_name\":\"PermissionRequest\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"touch perm-test.txt\",\"description\":\"Create a test file\"},\"permission_suggestions\":${SUGGEST:-[]}}" ;;
esac
start=$(date +%s)
# run hook in background to capture output
printf '%s' "$PAYLOAD" | "$HOOK" --source claude > "$DIR/hook-out-$1.json" &
HPID=$!
sleep "${HOLD:-2}"
if [ "${NOPOST:-0}" != 1 ]; then
  case "$1" in approve) "$DIR/post" approve;; approvealways) "$DIR/post" approvealways;; deny) "$DIR/post" deny;; answer) "$DIR/post" "answer:Blue";; esac
fi
wait $HPID
echo "hook exit=$? after $(( $(date +%s) - start ))s"; echo "stdout:"; cat "$DIR/hook-out-$1.json"; echo
if [ "${STOP:-1}" = 1 ]; then
send "{\"session_id\":\"$SID\",\"transcript_path\":\"/tmp/none.jsonl\",\"cwd\":\"$CWD\",\"hook_event_name\":\"Stop\",\"last_assistant_message\":\"Done: $1 test finished.\"}" >/dev/null
fi
echo "session=$SID"
