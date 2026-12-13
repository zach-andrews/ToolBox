# Architecture

## Goals

A portable, personal Claude Code environment that works the same on the Debian VM (`ai-dev`) and the Apple Silicon Mac Mini.

- **Git is the source of truth for configuration.** This directory holds it.
- **Sessions forget, files remember.** Durable knowledge lives in files: project knowledge in project repos (see the `handoff` skill), personal knowledge in Obsidian (not integrated yet).
- **Restrictions are enforced in code.** Permission deny rules and a PreToolUse hook back up the instructions in `CLAUDE.md`.
- **Simple.** Bash and jq only, no frameworks.

## Layers

```
ToolBox/Claude/  ──(setup.sh)──>  ~/.claude/
  CLAUDE.md        symlink         CLAUDE.md
  agents/x.md      symlink         agents/x.md
  skills/x/        symlink         skills/x/
  hooks/x          symlink         hooks/x
  settings.json    jq deep-merge   settings.json   (also holds Claude's runtime keys)
  bin/x            symlink         ~/.local/bin/x
```

Persistent sessions (see [SESSIONS.md](SESSIONS.md)):

```
sessions/sessions.conf ──> claude-sessions start <slug>
                             └─ tmux "claude-<slug>" (cwd = project)
                                  └─ claude remote-control --spawn same-dir --capacity 2 --permission-mode default
                                       └─ up to 2 conversations, shown in the Claude app
```

Claude Code also reads project-level `.claude/` and `CLAUDE.md` from each repository. Project-specific rules belong there, not here.

## Design decisions

| Decision | Why |
|---|---|
| Symlink one item at a time, never whole directories | `~/.claude/skills/` etc. can hold local or synced items (for example `skills/synced`). Per-item links coexist with them. |
| Merge `settings.json` instead of symlinking it | Claude Code writes runtime state (`theme`, `modelSettings`) to it. A symlink would put that churn in git, and an atomic rewrite could replace the symlink. |
| Repo-defined keys win and arrays are replaced | The repo stays authoritative for permissions and hooks, with no drift from stale local entries. The dry run shows the diff first. |
| Dry run by default, `--apply` required | Opt-in installation. Nothing in `Setup/` calls this script. |
| Backups in `~/.claude-toolbox-backups/<timestamp>/` | Outside `~/.claude/`, so they don't mix with Claude's own `backups/`. Nothing is ever deleted. |
| Explicit list of targets | The script never iterates over `~/.claude/`, so it can't touch credentials or session data by accident. |
| tmux for persistence, not systemd/launchd | Same on Linux and macOS, survives SSH disconnects, and the session name is a lock. Starting at boot is a later, OS-specific step. |
| Native Remote Control, ListAgents and SendMessage | No orchestration framework. External tools (e.g. Herder) are only worth considering if a native gap shows up. |
| `same-dir` spawn, capacity 2, plus `edit-lock` hook | Projects share one working tree; the hook keeps two conversations from editing one file at once. |
| Permission mode passed explicitly | Remote Control otherwise starts project sessions in auto mode. |
| Project instructions in each project repo | Only `assistant` (no remote of its own) is templated in ToolBox. |
| Hook path `$HOME/.claude/hooks/guard.sh` | The same settings work on Linux and macOS regardless of where the repo is cloned. |
| bash 3.2 compatible | macOS ships bash 3.2 at `/bin/bash`. |

## Extending

- **Agent:** add `agents/<name>.md` (frontmatter with `name`, `description`, `tools`).
- **Skill:** add `skills/<name>/SKILL.md`.
- **Hook:** add the script to `hooks/` and register it in `settings.json`. Add tests to `tests/`.
- Re-run `./setup.sh` (dry run first), then `--apply`.

## Out of scope (for now)

SSH keys, local models, Bitwarden/Vaultwarden integration, MCP servers, Obsidian integration and remote infrastructure access. Each needs its own plan and a security review before it's added.
