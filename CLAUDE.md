# ToolBox (AI Development session)

Personal setup and configuration, and the personal AI system (start with `Claude/docs/PROJECT.md`): `Setup/` (macOS bootstrap, Brewfile, VS Code, p10k) and `Claude/` (Claude Code config, hooks, skills, agents, session management). Global rules are in `Claude/CLAUDE.md`; read `Claude/README.md` and `Claude/docs/` before changing the Claude setup.

## Conventions

- Bash 3.2 compatible (macOS `/bin/bash`), Linux and macOS. No new dependencies beyond bash, jq, tmux, git.
- Scripts are dry-run or read-only by default. Destructive actions need an explicit flag.
- Changes to hooks or `settings.json` go through this repo: `Claude/setup.sh` (dry run), then `--apply`. Never edit `~/.claude/` directly.
- Tests: `bash Claude/tests/test-guard.sh`, `test-edit-lock.sh`, `test-sessions.sh`. Run the relevant ones after changes, and use the `reviewer` agent before committing significant changes.
- No host-specific values, session IDs, logs or secrets in the repo (`*.local.*` is git-ignored).

## Sessions

This repo provides `claude-sessions` and the `sessions` skill. This session usually runs as the **AI Development** server itself: don't stop or restart `toolbox` from here.
