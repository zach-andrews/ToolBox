# Architecture

## Goals

A portable, personal Claude Code environment that works the same on the Debian VM (`ai-dev`) and the Apple Silicon Mac Mini.

- **Git is the source of truth for configuration.** This directory holds it.
- **Sessions forget, files remember.** Durable knowledge lives in files: project knowledge in project repos (see the `handoff` skill), personal knowledge in the Obsidian vault under `llm/`. Claude Code auto memory is shared by every session at `llm/memory/` (`autoMemoryDirectory`); its `MEMORY.md` index loads at the start of each conversation.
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
                                  └─ claude remote-control --spawn same-dir --capacity 2 --permission-mode auto
                                       └─ up to 2 conversations, shown in the Claude app
```

Claude Code also reads project-level `.claude/` and `CLAUDE.md` from each repository. Project-specific rules belong there, not here.

### Sessions and roles

```
                       Claude app (phone, browser, desktop)
                                    │ Remote Control
   ┌──────────────────┬─────────────┴──────┬──────────────────────┐
Personal Assistant   AI Development     Home Infrastructure   Knowledge & Research
~/repos/assistant    ~/repos/ToolBox    ~/repos/home-lab      ~/repos/Obsidian
primary contact;     Claude config,     compose stack;        the vault;
delegates ──SendMessage──> specialists  read & propose only   edits notes
reads vault (Edit denied)
```

- The user talks to Personal Assistant by default. It answers directly, looks things up in the vault, and delegates specialist work by `SendMessage`. Specialists reply once and never forward, so chains stay one level deep.
- Every session loads the same user settings (deny rules, guard, edit lock, ask rules). Sessions run in auto mode (`defaultMode: auto`; `claude-sessions` passes `--permission-mode auto`). A peer's message never counts as the user's approval.
- Claude does all session management (start, trust, resume) through `claude-sessions` and the `sessions` skill. The user never needs a terminal.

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
| Auto mode by default | Autonomous execution is a goal: the user hands over a task and walks away. Guard, deny and ask rules stay. |
| Project instructions in each project repo | Every project, `assistant` included, has its own repo; ToolBox holds no copies. |
| Hook path `$HOME/.claude/hooks/guard.sh` | The same settings work on Linux and macOS regardless of where the repo is cloned. |
| bash 3.2 compatible | macOS ships bash 3.2 at `/bin/bash`. |

## Extending

- **Agent:** add `agents/<name>.md` (frontmatter with `name`, `description`, `tools`).
- **Skill:** add `skills/<name>/SKILL.md`.
- **Hook:** add the script to `hooks/` and register it in `settings.json`. Add tests to `tests/`.
- Re-run `./setup.sh` (dry run first), then `--apply`.

## Progress and roadmap

**Done (December 2026)**

- Versioned global config: instructions, deny rules, guard hook, `reviewer` agent, `handoff` skill (`setup.sh`).
- Four persistent project sessions on `ai-dev` (`claude-sessions`, tmux, Remote Control, manual permission mode), managed from the app. Folder trust is approved in chat, then answered by `claude-sessions trust`.
- Edit lock between concurrent conversations, and `ask` rules for stopping, trusting and killing sessions.
- Messaging between sessions verified live: discovery, request and reply, waking idle sessions, delegation by Personal Assistant, hooks active in the receiving session, approvals not bypassed, no forwarding.
- Personal Assistant reads the vault (search first, then a few notes); vault edits are denied there (verified).
- Guard distinguishes mentioning a secret from accessing it (quote-aware data stripping), and covers Vaultwarden container access and `docker compose config`.

**Next**

1. Move AI Development onto `claude-sessions` (manual mode, same-dir, capacity 2). The user restarts it; Claude doesn't stop its own server.
2. Mac Mini: clone, `setup.sh --apply`, clone the project repos (`assistant` included) into `~/repos`, `start all`. In that one terminal session, `claude-sessions trust assistant` (Personal Assistant can't appear in the app until its folder is trusted), then trust the other folders from Personal Assistant in chat.
3. Start at boot: a launchd LaunchAgent on the Mac (see SESSIONS.md), or a systemd user unit on Linux.
4. Push the commits once the user is happy (nothing is pushed yet).

**Later (each needs its own plan and security review)**

SSH or infrastructure access for Home Infrastructure, Vaultwarden-backed secrets at runtime, MCP servers, local models, sandboxing Bash, and a secret scanner on commits.

## Known limitations

Details are in [SESSIONS.md](SESSIONS.md) and [SECURITY.md](SECURITY.md).

- Remote Control conversations live in their server process. After a stop or reboot they must be resumed: `--continue` only works within about 4 hours, otherwise by session id.
- Sessions run only while `ai-dev` is up. Nothing starts at boot yet.
- Peer session names are generated; identify projects by the tmux name `ListAgents` shows.
- The guard, the edit lock and the `ask` rules are guardrails against mistakes and naive injection, not a sandbox (Bash can get around them).
- `additionalDirectories` grants full access; read-only comes from an `Edit` deny rule and doesn't cover Bash.
- macOS specifics (BWK awk, `lsof`, bash 3.2, Keychain login) are untested until the Mac Mini arrives.
