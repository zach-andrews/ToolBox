#!/usr/bin/env bash
# Claude Code hook: per-file edit locks between concurrent sessions.
#
# PreToolUse (Edit|MultiEdit|Write|NotebookEdit): the first session to edit a
# file holds it. Another session that tries to edit the same file within
# CLAUDE_EDIT_LOCK_TTL seconds (default 900) of the holder's last edit is
# blocked (exit 2) and told to coordinate. Each edit refreshes the lock.
#
# SessionEnd (argument "release"): removes the locks the ending session holds.
#
# Coordination aid, not a security control: it fails open (allows) on bad
# input, and edits made through Bash (sed -i, >, scripts) are not seen.
# Locks live in ${XDG_STATE_HOME:-~/.local/state}/claude-sessions/edit-locks,
# outside git. Delete a file there to release a lock by hand.

set -u

LOCK_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/claude-sessions/edit-locks"
TTL="${CLAUDE_EDIT_LOCK_TTL:-900}"
case "$TTL" in '' | *[!0-9]*) TTL=900 ;; esac

command -v jq >/dev/null 2>&1 || exit 0
input=$(cat)
sid=$(printf '%s' "$input" | jq -r '.session_id // empty' 2>/dev/null) || exit 0
[ -n "$sid" ] || exit 0

if [ "${1:-}" = release ]; then
  [ -d "$LOCK_DIR" ] || exit 0
  for f in "$LOCK_DIR"/*.lock; do
    [ -f "$f" ] || continue
    [ "$(sed -n 1p "$f" 2>/dev/null)" = "$sid" ] && rm -f "$f"
  done
  exit 0
fi

path=$(printf '%s' "$input" | jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' 2>/dev/null) || exit 0
[ -n "$path" ] || exit 0
case "$path" in
  /*) ;;
  *)
    cwd=$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)
    [ -n "$cwd" ] || exit 0
    path="$cwd/$path"
    ;;
esac

mkdir -p "$LOCK_DIR" 2>/dev/null || exit 0
key=$(printf '%s' "$path" | cksum | awk '{print $1 "-" $2}')
lock="$LOCK_DIR/$key.lock"
now=$(date +%s)

if [ -f "$lock" ]; then
  owner=$(sed -n 1p "$lock" 2>/dev/null)
  ts=$(sed -n 2p "$lock" 2>/dev/null)
  case "$ts" in '' | *[!0-9]*) ts=0 ;; esac
  held=$(sed -n 3p "$lock" 2>/dev/null)
  if [ "$owner" != "$sid" ] && [ "$held" = "$path" ] && [ $((now - ts)) -lt "$TTL" ]; then
    mins=$(((now - ts) / 60))
    echo "edit-lock: blocked: $path is being edited by another Claude session (${owner%%-*}…, last edit ${mins} min ago)." >&2
    echo "Coordinate first: tell the user, or message that session (ListAgents/SendMessage). The lock expires $((TTL / 60)) min after its last edit, or when that session ends." >&2
    exit 2
  fi
fi

tmp="$lock.$$"
printf '%s\n%s\n%s\n' "$sid" "$now" "$path" >"$tmp" 2>/dev/null && mv -f "$tmp" "$lock" 2>/dev/null
rm -f "$tmp" 2>/dev/null
exit 0
