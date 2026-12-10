# Claude

Version-controlled configuration for Claude Code: global instructions, settings and permissions, subagents, skills and guard hooks.

**Opt-in only.** Nothing else in ToolBox (`Setup/mac.sh`, the Brewfile, the VS Code setup) installs or configures Claude. Don't run this on work machines.

## Contents

| Path | Purpose | Installed as |
|---|---|---|
| `CLAUDE.md` | Global instructions | symlink `~/.claude/CLAUDE.md` |
| `settings.json` | Managed keys only: `permissions`, `hooks` | merged into `~/.claude/settings.json` |
| `agents/*.md` | Subagents (`reviewer`) | symlink per file in `~/.claude/agents/` |
| `skills/<name>/` | Skills (`handoff`) | symlink per directory in `~/.claude/skills/` |
| `hooks/*` | Guard hooks (`guard.sh`) | symlink per file in `~/.claude/hooks/` |
| `docs/` | [Architecture](docs/ARCHITECTURE.md), [Security](docs/SECURITY.md) | — |
| `tests/` | Hook tests | — |

## Usage

Requirements: bash, jq, Linux or macOS.

```bash
cd ~/repos/ToolBox/Claude
./setup.sh                      # dry run: shows every change, including a settings diff
./setup.sh --apply              # install
./setup.sh --uninstall          # dry run of uninstall
./setup.sh --uninstall --apply  # remove our symlinks and managed settings keys
bash tests/test-guard.sh        # run the guard hook tests
```

Restart Claude Code after installing. To check it's working, run `/agents` (shows `reviewer`) and `/hooks` (shows the PreToolUse guard).

## Behaviour

- **Conflicts.** An existing file or foreign symlink at a target path is moved to `~/.claude-toolbox-backups/<timestamp>/` before it is replaced. Nothing is deleted.
- **Settings.** The repo's `settings.json` is deep-merged into the local one. Keys the repo defines win, and arrays such as `permissions.allow` are replaced rather than combined. Everything else (theme, model settings, …) is kept. The previous file is backed up and the new one is written with mode 600.
- **Re-running.** Setup is idempotent, so re-run it after pulling changes to `settings.json`. Changes to symlinked files take effect without re-running.
- **Never touched.** `.credentials.json`, `history.jsonl`, `sessions/`, `projects/`, `plugins/` and other runtime data.
- **Uninstall.** Removes only symlinks that point into this repo, plus the settings keys this repo manages. Values those keys had before install are in the backup directory; nothing is restored automatically.

## Changing the config

Edit files here and commit. Don't edit through `~/.claude/` paths. The guard blocks edits to `~/.claude/settings.json` and `~/.claude/hooks/`, so changes to the guardrails go through git.

Add an agent or skill by creating `agents/<name>.md` or `skills/<name>/SKILL.md`, then re-run `./setup.sh --apply` to link it.
