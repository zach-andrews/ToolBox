# Claude

Version-controlled configuration for Claude Code: global instructions, settings and permissions, subagents, skills, guard hooks, and persistent per-project Remote Control sessions.

**Opt-in only.** Nothing else in ToolBox (`Setup/mac.sh`, the Brewfile, the VS Code setup) installs or configures Claude. Don't run this on work machines.

## Contents

| Path | Purpose | Installed as |
|---|---|---|
| `CLAUDE.md` | Global instructions | symlink `~/.claude/CLAUDE.md` |
| `settings.json` | Managed keys only: `permissions`, `hooks` | merged into `~/.claude/settings.json` |
| `agents/*.md` | Subagents (`reviewer`) | symlink per file in `~/.claude/agents/` |
| `skills/<name>/` | Skills (`handoff`, `sessions`) | symlink per directory in `~/.claude/skills/` |
| `hooks/*` | Hooks (`guard.sh`, `edit-lock.sh`) | symlink per file in `~/.claude/hooks/` |
| `bin/*` | Commands (`claude-sessions`) | symlink per file in `~/.local/bin/` |
| `sessions/sessions.conf` | Persistent project sessions | read by `claude-sessions` |
| `projects/<slug>/` | Templates for projects without their own repo (`assistant`) | `claude-sessions init <slug>` |
| `docs/` | [Architecture](docs/ARCHITECTURE.md), [Security](docs/SECURITY.md), [Sessions](docs/SESSIONS.md) | — |
| `tests/` | Hook and script tests | — |

## Usage

Requirements: bash, jq, tmux (for sessions), Linux or macOS. `claude-vault` also needs curl, the Bitwarden CLI (`bw`) and, for `ha-ws`, python3. `~/.local/bin` must be on `PATH`.

```bash
cd ~/repos/ToolBox/Claude
./setup.sh                      # dry run: shows every change, including a settings diff
./setup.sh --apply              # install
./setup.sh --uninstall          # dry run of uninstall
./setup.sh --uninstall --apply  # remove our symlinks and managed settings keys
bash tests/test-guard.sh        # run the guard hook tests
bash tests/test-edit-lock.sh    # edit-lock hook tests
bash tests/test-sessions.sh     # claude-sessions tests (private tmux server, starts nothing)
claude-sessions doctor          # check tools, security settings and folder trust
claude-sessions start all       # start every project's Remote Control server
```

See [docs/SESSIONS.md](docs/SESSIONS.md) for sessions: start vs. resume, limits, messaging and permissions.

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
