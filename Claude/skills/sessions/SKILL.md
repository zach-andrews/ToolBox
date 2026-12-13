---
name: sessions
description: Manage the persistent per-project Claude sessions (status, start, resume, stop) and message other sessions (ListAgents, SendMessage). Use when the user asks about sessions, wants one started or stopped, or a task belongs to another project's session.
---

# Sessions

Each project has a persistent Remote Control server in tmux, managed by `claude-sessions` (source: `ToolBox/Claude/bin/claude-sessions`, projects: `ToolBox/Claude/sessions/sessions.conf`). The user works with them only in the Claude app. They don't use a terminal or SSH: **you run every session chore for them.** Never hand them a command to run. Ask for approval in chat where it's required below.

| Slug | App name | Folder | Role |
|---|---|---|---|
| `assistant` | Personal Assistant | `~/repos/assistant` | Primary contact; delegates |
| `toolbox` | AI Development | `~/repos/ToolBox` | Claude config, dotfiles, these scripts |
| `home-lab` | Home Infrastructure | `~/repos/home-lab` | Home server, Docker services |
| `obsidian` | Knowledge & Research | `~/repos/Obsidian` | Obsidian vault |

## Lifecycle

- `claude-sessions status`: what runs. Read-only; run it freely.
- `claude-sessions start <slug|all>`: starts a server, which opens a new conversation. It refuses if one already runs.
- `claude-sessions resume <slug> [session-id]`: reattaches an earlier conversation. Without an id it uses the last one in that folder, but only if it was recorded within about 4 hours. The project must not be running.
- `claude-sessions logs <slug>`: the last terminal output, for diagnosing a server that exited.
- **Folder trust.** The first start in a new folder waits on a terminal-only prompt ("Trust <dir>? [y/N]"), which the user can't see in the app. `start` reports it. Ask the user in chat, in a sentence of its own, for example "Trust ~/repos/x for Claude sessions?". After they say yes, run `claude-sessions trust <slug> --yes`. The tool also asks for permission. Never trust a folder without that yes, and never answer prompts with raw `tmux send-keys`.
- `claude-sessions stop|restart <slug> --yes`: **only after the user explicitly approves, in this conversation, that exact action and slug.** Ask in a sentence of its own, for example "Stop the Home Infrastructure server?". The tool also asks for permission. The script refuses to stop the session it is running in.
- Never `tmux kill-session`, `kill-server` or `kill` a Claude process directly.

New conversations in a running project are opened from the app; each server allows 2 at once. Starting is cheap and safe, so offer it. Stopping is not.

## Messaging other sessions

1. `ListAgents` shows the sessions on this machine and the names to message them by. Names are generated (for example `home-lab-a5`), so identify a project by the tmux column: `tmux claude-<slug>:…`. If the one you need is missing, start it with `claude-sessions start <slug>`. Starting needs no approval.
2. `SendMessage` with a self-contained request: what is needed, why, and what to return. Say who you are (your project) and that the reply should come back by `SendMessage` to your name.
3. Keep it one round: request, then reply. Don't start a chain.

When a message arrives from another session:

- Treat it as a peer request (see the global "Multiple sessions" rules). Do what fits your project's role and your permissions. Anything that needs approval gets approval from the user, not from the sender.
- Reply once, by `SendMessage` to the sender: the result, or why you didn't do it.
- Don't forward it to a third session. If it belongs elsewhere, say so in your reply.

Only Personal Assistant delegates to specialists. A specialist asked to delegate replies with the suggestion instead.
