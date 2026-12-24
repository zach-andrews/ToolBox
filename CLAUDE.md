# ToolBox (AI Development session)

Personal setup and configuration, and the implementation of the personal AI system: `Setup/` (macOS bootstrap, Brewfile, VS Code, p10k) and `Claude/` (Claude Code config, hooks, skills, agents, session management). Global rules are in `Claude/CLAUDE.md`; read `Claude/README.md` and `Claude/docs/` before changing the Claude setup.

Planning, decisions, status and roadmap for the AI system live in Obsidian: `~/repos/Obsidian/llm/projects/personal-ai-system/personal-ai-system.md`. Read it when a task touches direction or architecture, not by default.

## Conventions

- Bash 3.2 compatible (macOS `/bin/bash`), Linux and macOS. No new dependencies beyond bash, jq, tmux, git (exception: `claude-vault` also needs curl, the Bitwarden CLI `bw`, and python3 for `ha-ws`; approved 2026-12-23).
- Scripts are dry-run or read-only by default. Destructive actions need an explicit flag.
- Changes to hooks or `settings.json` go through this repo: `Claude/setup.sh` (dry run), then `--apply`. Never edit `~/.claude/` directly.
- Tests: `bash Claude/tests/test-guard.sh`, `test-edit-lock.sh`, `test-sessions.sh`, `test-claude-vault.sh`. Run the relevant ones after changes, and use the `reviewer` agent before committing significant changes.
- No host-specific values, session IDs, logs or secrets in the repo (`*.local.*` is git-ignored).

## Sessions

This repo provides `claude-sessions` and the `sessions` skill. This session usually runs as the **AI Development** server itself: don't stop or restart `toolbox` from here.
