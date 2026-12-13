# Personal AI project

Source of truth for the user's personal AI system: why it exists, how it is built, what's done and what's next. Read this before working on the system. Details live in the other docs here (`SESSIONS.md`, `SECURITY.md`, `ARCHITECTURE.md`).

## Vision

A personal assistant used almost entirely through the Claude app (phone, desktop, any device): conversation, research, planning, personal context, and managing the user's own hardware and services. Delegation, context and infrastructure are handled behind the scenes. Success means the user stops thinking about sessions, agents, skills and orchestration in everyday use.

Principles (adopted from a friend's Claude Code setup, not copied tool for tool): sessions forget, files remember; small global instructions; focused project folders with their own CLAUDE.md; skills for recurring workflows; independent review when it's warranted; knowledge in Obsidian and project docs; config in Git; no credentials in repositories. Keep the work proportional: this should help the user get things done, not become a project to maintain.

## Architecture

```
Claude app
  └─ Personal Assistant   (one permanent Remote Control session, ~/repos/assistant, manual approval)
       ├─ infrastructure   subagent, on demand  → ~/repos/home-lab
       ├─ development      subagent, on demand  → ~/repos/ToolBox
       └─ research         subagent, on demand  → web research, larger note work
Knowledge: Obsidian vault (Synology Git), ToolBox, home-lab, other project repos
Hardware:  ai-dev VM now, Mac Mini later; Proxmox, Synology, Docker VM, Home Assistant (planned)
```

- Personal Assistant reaches the other repos through `additionalDirectories`. Subagents live in its `.claude/agents/` (template: `Claude/projects/assistant/`). Each one reads its repository's CLAUDE.md first.
- Separate project sessions (`claude-sessions start <slug>`) stay available for long work in one project, but only run when needed.
- Global config (`Claude/CLAUDE.md`, `settings.json`, hooks, `reviewer` agent, skills) is linked into `~/.claude` by `Claude/setup.sh`.

## Hosts and services

- **ai-dev** (temporary): Debian 13 VM on Proxmox, 192.168.1.45, 4 vCPU, 4 GB RAM, 32 GB disk. Runs Claude Code on the user's Pro subscription.
- **Mac Mini** (Apple Silicon, ordered): the permanent always-on host.
- Proxmox 192.168.1.30 (48 GB RAM); Docker VM 192.168.1.32 (24 GB); Synology DS1825+ 192.168.1.31.
- Services: Plex, Sonarr, Radarr, SABnzbd, Gluetun, Frigate, Vaultwarden, Nginx Proxy Manager, Ombi, Recyclarr, ZeroTier. Home Assistant is planned.

## Repositories

| Repo | Hosted | Role |
|---|---|---|
| ToolBox | GitHub | Machine setup and all AI config (this doc) |
| Obsidian | Synology Git Server, hourly immutable snapshots | Personal knowledge; don't restructure without reason |
| home-lab | GitHub | Home infrastructure config, docs, runbooks |
| assistant | local, created from the ToolBox template | Personal Assistant's working folder |

## Decisions

| Decision | Why |
|---|---|
| Projects are the unit of organisation | Each high-level project (repo) keeps its own CLAUDE.md, docs and skills, so context stays small and focused. Projects, sessions, subagents and conversations are separate concepts: fewer sessions doesn't mean fewer projects |
| One permanent Personal Assistant as entry point and coordinator, with a small context of its own | Four permanent sessions cluttered the app. Personal Assistant knows the projects, not their contents |
| Delegated work goes to that project's subagent | Runs in its own context and returns a summary; reads the project's CLAUDE.md and skills first (by instruction, verified); approval prompts reach the app, so it can make changes in the same conversation |
| Project sessions on demand | For an extended conversation about one project, start its session (full native project context), open it directly in the app, stop it afterwards |
| Headless runs (`claude -p` in the project folder) kept as an option | Verified: they load project context natively, but can't ask for approval, so they can only investigate. Use if a project's skills or settings outgrow the subagent approach |
| Access control is not a goal | All the user's own hardware and projects; organisation and ease of use matter more. Credential protection (guard, deny rules) and manual approval stay |
| Manual approval everywhere, no auto or bypass mode | The user approves actions; access is not authorization |
| Obsidian is Claude's memory; AI notes go in `llm/` | The user shouldn't maintain notes for Claude. "Remember this" authorizes a write; the user's own notes, deletes and restructuring need asking; no vault commits without approval. Enforced by instructions plus manual approval prompts, not a custom permission scheme |
| Guard hook plus deny rules, enforced in code | Prompts alone don't protect credentials. False-positive handling is finished; don't harden it further without a real case |
| Herder not used | Native Remote Control and subagents cover what's needed |
| Startup at boot deferred to the Mac Mini | Not worth building on a temporary VM |
| Claude is architect and implementer | Previously ChatGPT designed and Claude implemented; now one place |

## Done

Server memory upgrade; Docker VM 24 GB; ai-dev VM with Claude Code; GitHub auth; Obsidian moved to Synology Git with snapshots; Claude config in ToolBox (global instructions, settings, setup script, guard and edit-lock hooks, deny rules, `reviewer` agent, `handoff` and `sessions` skills); Remote Control from the app; per-project CLAUDE.md files; `claude-sessions` for persistent sessions (tested with four sessions and cross-session messages, now mostly unused); Personal Assistant subagents and `llm/` knowledge base (verified in the app); Home Infrastructure and Knowledge & Research sessions stopped.

## Next (objectives, in rough order)

1. Retire the AI Development session (Personal Assistant verified in the app 2026-12-13: subagent approval prompts and `llm/` notes work).
2. Use the `llm/` knowledge base in practice; adjust the conventions once real notes exist.
3. Move personal context from ChatGPT into Obsidian.
4. Controlled access to machines and services (scoped, with approval).
5. Vaultwarden where appropriate, without exposing credentials.
6. Skills as real recurring needs appear.
7. Mac Mini: migrate, then reliable startup and recovery (launchd), passwordless NAS auth.
8. Home Assistant and other services; local or secondary models only with a real use case.

## Known limitations

- Permission rules apply per session, not per subagent; subagents are limited by their tool list only.
- Folder trust can only be accepted in a terminal (`claude-sessions trust` does it with approval).
- Remote Control `--continue` only resumes recent conversations (about 4 hours).
- The guard blocks some harmless commands (e.g. mentions of secret file names outside plain text); use the file tools instead of working around it.
- macOS (bash 3.2, BSD awk) not yet tested.
