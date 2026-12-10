#!/usr/bin/env bash
# Claude Code PreToolUse guard.
#
# Reads the hook payload (JSON) on stdin. Exit 0 = allow, exit 2 = block
# (the stderr message is shown to Claude). Fails closed: if jq is missing or
# the payload can't be parsed, the tool call is blocked.
#
# This is a guardrail against mistakes, not a sandbox. Pattern matching on
# shell commands can be bypassed. See Claude/docs/SECURITY.md.

set -u

block() {
  echo "guard: blocked: $1" >&2
  exit 2
}

command -v jq >/dev/null 2>&1 || block "jq not found (guard fails closed)"

input=$(cat)
tool=$(printf '%s' "$input" | jq -er '.tool_name' 2>/dev/null) \
  || block "could not parse hook input"

# Secret locations, matched against file paths given to file tools.
PATH_SECRET_RE='(\.credentials\.json$|(^|/)\.ssh(/|$)|(^|/)\.env(\.[^/]*)?$|\.(pem|key|p12|pfx)$|(^|/)id_(rsa|ed25519|ecdsa|dsa)$|(^|/)\.aws/credentials$|(^|/)\.netrc$|(^|/)\.gnupg(/|$)|(^|/)bitwarden( cli)?(/|$)|vaultwarden)'

# Secret locations, matched against shell command text.
CMD_SECRET_RE='(\.credentials\.json|(^|[/[:space:]~"'"'"'=])\.ssh(/|[[:space:]"'"'"']|$)|(^|[/[:space:]"'"'"'=])\.env(\.[A-Za-z0-9_-]+)?([[:space:];|&)"'"'"']|$)|\.pem([^A-Za-z0-9_]|$)|id_(rsa|ed25519|ecdsa|dsa)([^.A-Za-z0-9_]|$)|\.aws/credentials|(^|[/[:space:]~])\.netrc|\.gnupg(/|[[:space:]]|$)|\.config/bitwarden|application support/bitwarden|vaultwarden)'

# Environment dumps (may expose tokens held in env vars).
CMD_ENVDUMP_RE='(^|[;&|(][[:space:]]*)(printenv|env|export -p|declare -x)[[:space:]]*($|[;&|>)])'

# Bitwarden CLI secret access.
CMD_BW_RE='(^|[;&|([:space:]])bw[[:space:]]+(get|unlock|export|list|login|serve)([[:space:]]|$)'

# Recursive delete of /, ~ or $HOME.
CMD_RMROOT_RE='(^|[;&|([:space:]])rm[[:space:]]+([^;&|]*[[:space:]])?(-[A-Za-z]*[rR][A-Za-z]*|--recursive)([[:space:]][^;&|]*)?[[:space:]]["'"'"']?(/|/\*|~|~/|~/\*|\$HOME|\$HOME/|\$HOME/\*|\$\{HOME\}|\$\{HOME\}/)["'"'"']?([[:space:];&|]|$)'

# Force push (including +refspec), discarding uncommitted work.
CMD_FORCEPUSH_RE='git[[:space:]]+([^;&|]*[[:space:]])?push([[:space:]][^;&|]*)?[[:space:]](-f|--force|--force-with-lease|--force-if-includes)([[:space:]=]|$)|git[[:space:]]+([^;&|]*[[:space:]])?push[[:space:]][^;&|]*[[:space:]]\+[^[:space:]]'
CMD_DISCARD_RE='git[[:space:]]+([^;&|]*[[:space:]])?(reset[[:space:]][^;&|]*--hard|clean[[:space:]]+(-[A-Za-z]*[fF]|--force))'

# Piping a download straight into a shell.
CMD_PIPESH_RE='(curl|wget)[^;&]*\|[[:space:]]*(sudo[[:space:]]+)?(ba|z|da|k)?sh([[:space:]]|$)'

matches() { printf '%s' "$2" | grep -qiE -- "$1"; }

check_path() {
  local p="$1"
  [ -z "$p" ] && return 0
  if matches "$PATH_SECRET_RE" "$p"; then
    block "$tool on a secret/credential path: $p"
  fi
}

# Edits to the installed guard and merged settings must happen in the ToolBox
# repo (reviewed through git), not via ~/.claude.
check_self_protect() {
  local p="$1"
  case "$p" in
    "$HOME/.claude/settings.json" | "~/.claude/settings.json" | \
      "$HOME/.claude/hooks/"* | "~/.claude/hooks/"*)
      block "$tool on Claude guard config ($p); edit the ToolBox repo instead"
      ;;
  esac
}

case "$tool" in
  Bash)
    cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // empty')
    [ -z "$cmd" ] && exit 0
    matches "$CMD_SECRET_RE" "$cmd" && block "command references a secret/credential location"
    matches "$CMD_ENVDUMP_RE" "$cmd" && block "dumping the environment may expose secrets"
    matches "$CMD_BW_RE" "$cmd" && block "Bitwarden CLI secret access is not allowed"
    matches "$CMD_RMROOT_RE" "$cmd" && block "recursive delete of / or home directory"
    matches "$CMD_FORCEPUSH_RE" "$cmd" && block "force push; ask the user to run it manually"
    matches "$CMD_DISCARD_RE" "$cmd" && block "git reset --hard / git clean -f discards work; ask the user"
    matches "$CMD_PIPESH_RE" "$cmd" && block "piping a download into a shell"
    ;;
  Read | Edit | MultiEdit | Write)
    p=$(printf '%s' "$input" | jq -r '.tool_input.file_path // empty')
    check_path "$p"
    [ "$tool" != "Read" ] && check_self_protect "$p"
    ;;
  NotebookEdit)
    p=$(printf '%s' "$input" | jq -r '.tool_input.notebook_path // empty')
    check_path "$p"
    ;;
  Grep)
    p=$(printf '%s' "$input" | jq -r '.tool_input.path // empty')
    check_path "$p"
    ;;
esac

exit 0
