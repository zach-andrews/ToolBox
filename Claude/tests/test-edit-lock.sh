#!/usr/bin/env bash
# Tests for Claude/hooks/edit-lock.sh. Run: bash Claude/tests/test-edit-lock.sh
set -u

HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)/hooks/edit-lock.sh"
XDG_STATE_HOME="$(mktemp -d)"
export XDG_STATE_HOME
trap 'rm -rf "$XDG_STATE_HOME"' EXIT
pass=0
fail=0

edit() { jq -cn --arg s "$1" --arg p "$2" --arg t "${3:-Edit}" '{session_id:$s,cwd:"/work",tool_name:$t,tool_input:{file_path:$p}}'; }

expect() { # expect <allow|block> <label> <json> [hook args]
  local want="$1" label="$2" json="$3" rc got
  shift 3
  printf '%s' "$json" | bash "$HOOK" "$@" 2>/dev/null
  rc=$?
  case $rc in 0) got=allow ;; 2) got=block ;; *) got="exit$rc" ;; esac
  if [ "$got" = "$want" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: expected $want, got $got: $label"; fi
}

expect allow "A takes a free file"            "$(edit A /work/x.txt)"
expect allow "A edits it again"               "$(edit A /work/x.txt Write)"
expect block "B blocked on A's file"          "$(edit B /work/x.txt)"
expect block "relative path resolves to same" "$(edit B x.txt)"
expect allow "B edits another file"           "$(edit B /work/y.txt)"
expect block "A blocked on B's file"          "$(edit A /work/y.txt)"
expect allow "release A (SessionEnd)"         '{"session_id":"A","hook_event_name":"SessionEnd"}' release
expect allow "B takes x after A released"     "$(edit B /work/x.txt)"
expect block "B's y lock survived A release"  "$(edit A /work/y.txt)"
CLAUDE_EDIT_LOCK_TTL=0 expect allow "expired lock (TTL 0)" "$(edit A /work/y.txt)"
expect allow "notebook_path handled"          '{"session_id":"C","tool_name":"NotebookEdit","tool_input":{"notebook_path":"/work/n.ipynb"}}'
expect block "notebook locked for others"     '{"session_id":"D","tool_name":"NotebookEdit","tool_input":{"notebook_path":"/work/n.ipynb"}}'
expect allow "fails open: bad JSON"           'not json'
expect allow "fails open: no session id"      '{"tool_name":"Edit","tool_input":{"file_path":"/work/x.txt"}}'
expect allow "no path"                        '{"session_id":"B","tool_name":"Edit","tool_input":{}}'

# Stale timestamp (older than TTL) is reclaimed.
lock=$(ls "$XDG_STATE_HOME"/claude-sessions/edit-locks/*.lock | head -n1)
held=$(sed -n 3p "$lock")
printf 'Z\n1\n%s\n' "$held" >"$lock"
expect allow "stale lock reclaimed" "$(edit A "$held")"

echo "edit-lock tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
