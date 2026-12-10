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
| Hook path `$HOME/.claude/hooks/guard.sh` | The same settings work on Linux and macOS regardless of where the repo is cloned. |
| bash 3.2 compatible | macOS ships bash 3.2 at `/bin/bash`. |

## Extending

- **Agent:** add `agents/<name>.md` (frontmatter with `name`, `description`, `tools`).
- **Skill:** add `skills/<name>/SKILL.md`.
- **Hook:** add the script to `hooks/` and register it in `settings.json`. Add tests to `tests/`.
- Re-run `./setup.sh` (dry run first), then `--apply`.

## Out of scope (for now)

SSH keys, local models, Bitwarden/Vaultwarden integration, MCP servers, Obsidian integration and remote infrastructure access. Each needs its own plan and a security review before it's added.
