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
PATH_SECRET_RE='(\.credentials\.json$|(^|/)\.ssh(/|$)|(^|/)\.env(\.[^/]*)?$|\.(pem|key|p12|pfx)$|(^|/)id_(rsa|ed25519|ecdsa|dsa)$|(^|/)\.aws/credentials$|(^|/)\.netrc$|(^|/)\.gnupg(/|$)|(^|/)bitwarden( cli)?(/|$)|(^|/)(vaultwarden|bitwardenrs)([_-][^/]*)?(/|$)|vw-data|(^|/)\.config/+(\./+)*claude-vault(/|$)|(^|/)claude-vault-tmp\.)'

# Secret locations, matched against shell command text. (bitwarden/ is the
# Vaultwarden data directory in home-lab. .config/claude-vault holds Claude's
# Bitwarden login, and claude-vault-tmp.XXXXXX is that script's temp directory.)
CMD_SECRET_RE='(\.credentials\.json|(^|[/[:space:]~"'"'"'=<>(`])\.ssh(/|[[:space:]"'"'"';|&)<>`\]|$)|(^|[/[:space:]"'"'"'=<>(`])\.env(\.[A-Za-z0-9_-]+)?([[:space:];|&)<>`"'"'"'\]|$)|\.pem([^A-Za-z0-9_]|$)|id_(rsa|ed25519|ecdsa|dsa)([^.A-Za-z0-9_]|$)|\.aws/credentials|(^|[/[:space:]~])\.netrc|\.gnupg(/|[[:space:]]|$)|\.config/bitwarden|application support/bitwarden|(^|[/[:space:]~"'"'"'=])bitwarden/|/bitwarden([[:space:]"'"'"';|&):*`]|$)|\.config/claude-vault|(^|[/[:space:]~"'"'"'=])claude-vault/|claude-vault-tmp)'

# Vaultwarden data and container (bitwardenrs is the container name in
# home-lab). Naming the service is allowed (grep, curl, docker ps, logs,
# restart). Blocked: the name as part of a path or glob, as an argument to a
# command that reads or copies files, and docker commands that open the
# container or show its config (exec, cp, inspect, run, ...). A path ends the
# name with / * : whitespace, a quote or ;|&), so vaultwarden.md and a host
# name like vaultwarden.home.lan pass. The image name vaultwarden/server is
# removed before matching (vw_text).
VW_NAME='(vaultwarden|bitwardenrs|vw-data)'
CMD_VW_PATH_RE="[/~*]$VW_NAME([_-][A-Za-z0-9_-]*)?([/*:[:space:]\"';|&)\`]|$)|$VW_NAME[A-Za-z0-9_-]*[/*]"
CMD_VW_FILE_RE="(^|[;&|([:space:]])(cat|less|more|head|tail|cp|mv|rsync|scp|tar|zip|sqlite3|ls|cd|find|du|strings|xxd|od|base64)[[:space:]]([^;&|]*[[:space:]])?['\"]?($VW_NAME|bitwarden([[:space:]/'\"]|$))"
CMD_VW_DOCKER_RE="docker(-compose)?([[:space:]][^;&|]*)?[[:space:]](exec|cp|inspect|export|commit|attach|debug|diff|run)[[:space:]]([^;&|]*)?$VW_NAME"

# `docker compose config` (alias: convert) prints the compose file with .env values filled in.
CMD_COMPOSE_CONFIG_RE='docker([[:space:]]+compose|-compose)([[:space:]]+[^;&|]*)?[[:space:]](config|convert)([[:space:]]|$)'
CMD_QUIET_RE='[[:space:]](--quiet|-q)([[:space:]]|$)'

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

# Remove text that is data, never executed, so that mentioning a secret
# location (in a doc, a note, a commit message) isn't mistaken for accessing
# it. Allowlist design: a small quote-aware lexer (POSIX awk, linear time)
# strips ONLY when the whole command is one of two kinds, joined by
# newline, ;, && or ||:
#   - writers: cat, tee, echo, printf (no options), mkdir, with plain file
#     redirections and heredocs, none targeting files something runs later
#     (.git/, .gitconfig, shell rc files, .envrc, .claude/, autostart);
#   - git: only `git [-C dir] commit|add|status ...`, with no redirections
#     or heredocs. Never both on one line: git runs programs named in its
#     config (aliases, fsmonitor, pager, hooks), so a line that could write
#     .git/config must not also run git.
# A quoted option word ('-c', "-v") also disables stripping. It replaces:
#   1. bodies of heredocs whose delimiter is exactly 'X', "X" or \X
#      (X = [A-Za-z0-9_]+) on cat or tee: no expansion happens there;
#   2. echo/printf arguments that are one literal quoted word
#      ('...' or "..." containing no $ ` \);
#   3. such a word right after -m/--message (or -am etc.) in `git ... commit`.
# Anything else disables stripping and the full command is checked, as
# before: any unquoted or double-quoted $ or backtick, ( ) { }, a pipe, a
# lone &, <<<, an unquoted heredoc body with $ or `, an odd heredoc
# delimiter, a command word not on the list (including VAR=x, paths,
# functions, keywords), an unterminated quote or heredoc, more than 200
# replacements, or input over 256 KB. Redirect targets are never replaced.
STRIP_AWK='
function allowed(w) { return (w == "cat" || w == "tee" || w == "echo" || w == "printf" || w == "git" || w == "mkdir") }
function del(a, b) { if (++nd > 200) { bad = 1; return }; da[nd] = a; db[nd] = b }
# Files whose content something runs later (git config and hooks, shell
# startup files, Claude project settings, autostart): writing stripped data
# there would turn it into code.
# Globs count as sensitive (bash expands a redirect glob that matches one
# file), and the comparison ignores case (macOS file systems usually do).
function sensitive(p) {
  if (p ~ /[*?[]/) return 1
  p = tolower(p)
  return p ~ /(^|\/)\.git(\/|$)|(^|\/)\.git(attributes|modules|config)$|(^|\/)\.(bashrc|bash_profile|bash_login|bash_logout|bash_aliases|profile|zshrc|zprofile|zshenv|zlogin|envrc|inputrc|mcp\.json)$|(^|\/)\.claude(\/|$)|(^|\/)\.config\/(git|fish|systemd|autostart)(\/|$)|(^|\/)library\/launchagents(\/|$)/
}
function endword(   w, lit, st, u) {
  if (!ws) return
  st = ws; w = substr(s, ws, i - ws)
  lit = (segs == 1 && !unq && seglit)
  ws = 0; segs = 0; unq = 0; seglit = 1
  # u: the word without quotes and backslashes, roughly as the command sees it.
  u = w; gsub(/[\\"'"'"']/, "", u)
  if (redir) { redir = 0; if (sensitive(u)) bad = 1; return }
  # An option written with quotes or backslashes ('"'"'-c'"'"', \-v) would slip
  # past the checks below.
  if (u != w && u ~ /^-/) { bad = 1; return }
  if (argn == 0) {
    if (!allowed(w)) { bad = 1; return }
    cmd = w; argn = 1; prev = ""; gst = 0; gsc = ""
    if (cmd == "git") hasgit = 1; else haswriter = 1
    return
  }
  if (cmd == "printf" && u ~ /^-/) { bad = 1; return }
  if (cmd == "tee" && sensitive(u)) { bad = 1; return }
  if (cmd == "git") {
    # git [-C <dir>] (commit|add|status) ...: nothing else, so no -c,
    # aliases or other subcommands that run configured programs.
    if (gst == 0) {
      if (w == "-C") gst = 1
      else if (w == "commit" || w == "add" || w == "status") { gst = 2; gsc = w }
      else { bad = 1; return }
      prev = w; argn++; return
    }
    if (gst == 1) { gst = 0; prev = w; argn++; return }
    if (lit && gsc == "commit" && (prev == "-m" || prev == "-am" || prev == "--message")) del(st, i - 1)
    prev = w; argn++; return
  }
  if (lit && (cmd == "echo" || cmd == "printf")) del(st, i - 1)
  prev = w; argn++
}
function sep() { endword(); if (redir) bad = 1; if (argn && cmd == "git" && gst != 2) bad = 1; argn = 0; cmd = "" }
function heredocs(   k, bst, st, line, cmp) {
  for (k = 1; k <= nh; k++) {
    bst = i
    for (;;) {
      if (i > n) { bad = 1; return }
      st = i
      while (i <= n && substr(s, i, 1) != "\n") i++
      line = substr(s, st, i - st)
      if (i <= n) i++
      cmp = line
      if (htabs[k]) sub(/^\t+/, "", cmp)
      if (cmp == hdelim[k]) break
      if (!hq[k] && (index(line, "$") || index(line, "`"))) { bad = 1; return }
    }
    if (hstrip[k] && st > bst) del(bst, st - 2)
  }
  nh = 0
}
{ s = (NR == 1 ? $0 : s "\n" $0) }
END {
  n = length(s)
  if (n > 262144) { printf "%s", s; exit }
  i = 1; ws = 0; segs = 0; unq = 0; seglit = 1; argn = 0; nh = 0; nd = 0; bad = 0; redir = 0
  while (i <= n && !bad) {
    c = substr(s, i, 1)
    if (c == "\\") {
      if (substr(s, i + 1, 1) == "\n") { endword(); i += 2; continue }
      if (!ws) ws = i
      unq = 1; i += 2; continue
    }
    if (c == q) {
      if (!ws) ws = i
      j = i + 1
      while (j <= n && substr(s, j, 1) != q) j++
      if (j > n) { bad = 1; break }
      segs++; i = j + 1; continue
    }
    if (c == "\"") {
      if (!ws) ws = i
      j = i + 1
      while (j <= n && (d = substr(s, j, 1)) != "\"") {
        if (d == "\\") { seglit = 0; j += 2; continue }
        if (d == "$" || d == "`") { bad = 1; break }
        j++
      }
      if (bad || j > n) { bad = 1; break }
      segs++; i = j + 1; continue
    }
    if (c == "$" || c == "`" || c == "(" || c == ")" || c == "{" || c == "}") { bad = 1; break }
    if (c == "#" && !ws) { while (i <= n && substr(s, i, 1) != "\n") i++; continue }
    if (c == " " || c == "\t") { endword(); i++; continue }
    if (c == "\n") { sep(); i++; if (nh) heredocs(); continue }
    if (c == "<" && substr(s, i + 1, 1) == "<") {
      endword()
      if (substr(s, i + 2, 1) == "<" || argn == 0) { bad = 1; break }
      j = i + 2; tabs = 0; quoted = 0
      if (substr(s, j, 1) == "-") { tabs = 1; j++ }
      while (substr(s, j, 1) == " " || substr(s, j, 1) == "\t") j++
      d = substr(s, j, 1)
      if (d == q || d == "\"") { quoted = 1; j++ }
      else if (d == "\\") { quoted = 1; j++; d = "" }
      else d = ""
      k = j
      while (k <= n && substr(s, k, 1) ~ /[A-Za-z0-9_]/) k++
      if (k == j) { bad = 1; break }
      delim = substr(s, j, k - j)
      if (d != "") { if (substr(s, k, 1) != d) { bad = 1; break }; k++ }
      e = substr(s, k, 1)
      if (!(k > n || e == " " || e == "\t" || e == "\n" || e == ";" || e == "&" || e == "|" || e == ">" || e == "<")) { bad = 1; break }
      anyhd = 1; nh++; hdelim[nh] = delim; htabs[nh] = tabs; hq[nh] = quoted
      hstrip[nh] = (quoted && (cmd == "cat" || cmd == "tee"))
      i = k; continue
    }
    if ((c == ">" || c == "<") && substr(s, i + 1, 1) == "&") { endword(); i += 2; redir = 1; anyredir = 1; continue }
    if (c == "&" && substr(s, i + 1, 1) == ">") {
      endword(); i += 2; if (substr(s, i, 1) == ">") i++
      redir = 1; anyredir = 1; continue
    }
    if (c == ">" || c == "<") {
      endword(); i++
      if (c == ">" && (substr(s, i, 1) == ">" || substr(s, i, 1) == "|")) i++
      redir = 1; anyredir = 1; continue
    }
    if (c == ";") { sep(); i++; if (substr(s, i, 1) == ";") bad = 1; continue }
    if (c == "&" || c == "|") {
      if (substr(s, i + 1, 1) != c) { bad = 1; break }
      sep(); i += 2; continue
    }
    if (!ws) ws = i
    unq = 1; i++
  }
  if (!bad) { endword(); if (nh || redir) bad = 1 }
  # git runs programs named in its config (aliases, fsmonitor, pager, hooks,
  # filters), so a line must not both write files and run git: a git line
  # has no writers, redirects or heredocs.
  if (hasgit && (haswriter || anyredir || anyhd)) bad = 1
  if (!bad && argn && cmd == "git" && gst != 2) bad = 1
  if (bad || nd == 0) { printf "%s", s; exit }
  out = ""; p = 1
  for (k = 1; k <= nd; k++) { out = out substr(s, p, da[k] - p) "__DATA__"; p = db[k] + 1 }
  printf "%s", out substr(s, p)
}'

strip_data() { printf '%s\n' "$1" | awk -v q="'" "$STRIP_AWK"; }

# The text the Bash checks run on: the command with its data stripped, or
# the full command if stripping isn't safe (strip_data returns it unchanged)
# or awk failed.
analysed_text() {
  local stripped
  stripped=$(strip_data "$1") || { printf '%s' "$1"; return; }
  printf '%s' "$stripped"
}

# compose config without --quiet, checked per command segment.
compose_config_unquiet() {
  local seg
  while IFS= read -r seg; do
    matches "$CMD_COMPOSE_CONFIG_RE" "$seg" && ! matches "$CMD_QUIET_RE" "$seg" && return 0
  done <<EOF_SEGS
$(printf '%s\n' "$1" | tr ';&|' '\n\n\n')
EOF_SEGS
  return 1
}

case "$tool" in
  Bash)
    cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // empty')
    [ -z "$cmd" ] && exit 0
    text=$(analysed_text "$cmd")
    matches "$CMD_SECRET_RE" "$text" && block "command references a secret/credential location"
    vw_text=$(printf '%s' "$text" | sed 's#[Vv]aultwarden/server##g')
    { matches "$CMD_VW_PATH_RE" "$vw_text" || matches "$CMD_VW_FILE_RE" "$vw_text" || matches "$CMD_VW_DOCKER_RE" "$vw_text"; } \
      && block "command touches Vaultwarden data or opens its container"
    compose_config_unquiet "$text" && block "docker compose config prints .env values; use --quiet"
    matches "$CMD_ENVDUMP_RE" "$text" && block "dumping the environment may expose secrets"
    matches "$CMD_BW_RE" "$text" && block "Bitwarden CLI secret access is not allowed"
    matches "$CMD_RMROOT_RE" "$text" && block "recursive delete of / or home directory"
    matches "$CMD_FORCEPUSH_RE" "$text" && block "force push; ask the user to run it manually"
    matches "$CMD_DISCARD_RE" "$text" && block "git reset --hard / git clean -f discards work; ask the user"
    matches "$CMD_PIPESH_RE" "$text" && block "piping a download into a shell"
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
