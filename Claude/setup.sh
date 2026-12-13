#!/usr/bin/env bash
# Opt-in installer for the ToolBox Claude Code configuration.
#
#   ./setup.sh                      dry run: show what would change
#   ./setup.sh --apply              install (symlinks + settings merge)
#   ./setup.sh --uninstall          dry run of uninstall
#   ./setup.sh --uninstall --apply  uninstall
#
# Never touches credentials, history, sessions or other Claude runtime data.
# Anything it would replace is first moved to ~/.claude-toolbox-backups/<timestamp>/.
# Compatible with Linux and macOS (bash 3.2+). Requires jq.

set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
CLAUDE_DIR="$HOME/.claude"
BACKUP_DIR="$HOME/.claude-toolbox-backups/$(date +%Y%m%d-%H%M%S)"
SETTINGS="$CLAUDE_DIR/settings.json"
REPO_SETTINGS="$SRC_DIR/settings.json"
BIN_DIR="$HOME/.local/bin" # commands from bin/ are linked here (must be on PATH)

APPLY=0
MODE=install
CHANGES=0

usage() { sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1 ;;
    --uninstall) MODE=uninstall ;;
    -h | --help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
  esac
  shift
done

say() { printf '%s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# Run a command, or just describe it in dry-run mode.
run() {
  CHANGES=$((CHANGES + 1))
  if [ "$APPLY" -eq 1 ]; then
    say "  + $*"
    "$@"
  else
    say "  would: $*"
  fi
}

preflight() {
  case "$(uname -s)" in
    Linux | Darwin) ;;
    *) die "unsupported OS: $(uname -s)" ;;
  esac
  [ "$(id -u)" -ne 0 ] || die "do not run as root"
  command -v jq >/dev/null 2>&1 || die "jq is required (brew install jq / apt install jq)"
  case "$SRC_DIR/" in
    "$CLAUDE_DIR"/*) die "run this from the ToolBox repo, not from inside $CLAUDE_DIR" ;;
  esac
  [ -f "$REPO_SETTINGS" ] || die "missing $REPO_SETTINGS"
  jq -e 'type == "object"' "$REPO_SETTINGS" >/dev/null || die "invalid JSON in $REPO_SETTINGS"
}

# Print "<source>\t<target>" for every managed item. Targets are relative to
# ~/.claude, except "bin:<name>", which means $BIN_DIR/<name>.
# An explicit list: the script never iterates over ~/.claude itself.
targets() {
  local f
  printf '%s\t%s\n' "$SRC_DIR/CLAUDE.md" "CLAUDE.md"
  for f in "$SRC_DIR"/agents/*.md; do
    [ -f "$f" ] && printf '%s\t%s\n' "$f" "agents/$(basename "$f")"
  done
  for f in "$SRC_DIR"/skills/*/; do
    [ -f "$f/SKILL.md" ] && printf '%s\t%s\n' "${f%/}" "skills/$(basename "$f")"
  done
  for f in "$SRC_DIR"/hooks/*; do
    [ -f "$f" ] && printf '%s\t%s\n' "$f" "hooks/$(basename "$f")"
  done
  for f in "$SRC_DIR"/bin/*; do
    [ -f "$f" ] && printf '%s\t%s\n' "$f" "bin:$(basename "$f")"
  done
}

dest() { # dest <rel>: absolute target path
  case "$1" in
    bin:*) printf '%s/%s' "$BIN_DIR" "${1#bin:}" ;;
    *) printf '%s/%s' "$CLAUDE_DIR" "$1" ;;
  esac
}

backup() { # backup <path> <rel>
  run mkdir -p "$(dirname "$BACKUP_DIR/$2")"
  run mv "$1" "$BACKUP_DIR/$2"
}

link_one() { # link_one <src> <rel>
  local src="$1" rel="$2" dst
  dst="$(dest "$2")"
  if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
    say "ok      $rel"
    return
  fi
  if [ -L "$dst" ] || [ -e "$dst" ]; then
    say "CONFLICT $rel exists ($( [ -L "$dst" ] && echo "symlink -> $(readlink "$dst")" || echo "not ours")); backing up"
    backup "$dst" "${rel/bin:/bin/}"
  else
    say "link    $rel"
  fi
  [ -d "$(dirname "$dst")" ] || run mkdir -p "$(dirname "$dst")"
  run ln -s "$src" "$dst"
}

unlink_one() { # unlink_one <src> <rel>
  local src="$1" rel="$2" dst
  dst="$(dest "$2")"
  if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
    say "unlink  $rel"
    run rm "$dst"
  elif [ -L "$dst" ] || [ -e "$dst" ]; then
    say "skip    $rel (not a link to this repo; left alone)"
  fi
}

# Write new settings JSON ($1 = file) to $SETTINGS, with a backup and a diff.
write_settings() {
  local new="$1"
  if [ -f "$SETTINGS" ] && cmp -s <(jq -S . "$SETTINGS") <(jq -S . "$new"); then
    say "ok      settings.json (managed keys up to date)"
    return
  fi
  say "update  settings.json:"
  diff -u <( [ -f "$SETTINGS" ] && jq -S . "$SETTINGS" || echo '{}' ) <(jq -S . "$new") \
    | sed '1,2d; s/^/          /' || true
  [ -f "$SETTINGS" ] && { run mkdir -p "$BACKUP_DIR"; run cp -p "$SETTINGS" "$BACKUP_DIR/settings.json"; }
  [ -d "$CLAUDE_DIR" ] || run mkdir -p "$CLAUDE_DIR"
  if [ "$APPLY" -eq 1 ]; then
    local tmp
    tmp="$(mktemp "$CLAUDE_DIR/.settings.json.XXXXXX")"
    cp "$new" "$tmp"
    jq -e 'type == "object"' "$tmp" >/dev/null || { rm -f "$tmp"; die "merged settings invalid; nothing written"; }
    run mv "$tmp" "$SETTINGS"
  else
    run mv "<merged settings>" "$SETTINGS"
  fi
}

current_settings() { # prints current settings JSON, or {} if absent
  if [ -L "$SETTINGS" ]; then
    die "$SETTINGS is a symlink; this setup merges into a regular file. Resolve it manually first."
  elif [ -f "$SETTINGS" ]; then
    jq -e 'type == "object"' "$SETTINGS" >/dev/null 2>&1 || die "$SETTINGS is not valid JSON; fix it first"
    cat "$SETTINGS"
  else
    echo '{}'
  fi
}

merge_settings() {
  local cur new
  cur="$(mktemp)"; new="$(mktemp)"
  current_settings >"$cur"
  # Deep merge: keys defined in the repo win (arrays replaced); all other keys kept.
  jq -s '.[0] * .[1]' "$cur" "$REPO_SETTINGS" >"$new"
  write_settings "$new"
  rm -f "$cur" "$new"
}

unmerge_settings() {
  [ -f "$SETTINGS" ] || return 0
  local cur new
  cur="$(mktemp)"; new="$(mktemp)"
  current_settings >"$cur"
  # Remove each non-object leaf that the repo manages (e.g. permissions.allow, hooks.PreToolUse).
  jq --slurpfile r "$REPO_SETTINGS" '
    ($r[0] | [paths(type != "object") | select(all(.[]; type == "string"))]) as $ps
    | delpaths($ps)' "$cur" >"$new"
  write_settings "$new"
  rm -f "$cur" "$new"
}

main() {
  preflight
  if [ "$APPLY" -eq 1 ]; then
    say "ToolBox Claude setup ($MODE) — APPLYING changes to $CLAUDE_DIR"
  else
    say "ToolBox Claude setup ($MODE) — DRY RUN, nothing will be changed"
  fi
  say "source: $SRC_DIR"
  say ""

  local src rel
  while IFS="$(printf '\t')" read -r src rel; do
    if [ "$MODE" = install ]; then link_one "$src" "$rel"; else unlink_one "$src" "$rel"; fi
  done < <(targets)

  if [ "$MODE" = install ]; then merge_settings; else unmerge_settings; fi

  say ""
  if [ "$CHANGES" -eq 0 ]; then
    say "Nothing to do."
  elif [ "$APPLY" -eq 1 ]; then
    [ -d "$BACKUP_DIR" ] && say "Backups: $BACKUP_DIR"
    say "Done. Restart Claude Code to pick up the changes."
  else
    say "Dry run only. Re-run with --apply to make these changes."
  fi
}

main
