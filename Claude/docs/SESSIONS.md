# Persistent sessions

One persistent Claude Code Remote Control server per project, used from the Claude app (claude.ai/code, desktop or mobile). Claude and its tools run on this machine; the app only shows the session.

## Pieces

| Piece | What it does |
|---|---|
| `sessions/sessions.conf` | Projects: `slug\|App name\|directory`. Host-specific overrides go in `sessions.local.conf` (git-ignored). |
| `bin/claude-sessions` | start, resume, stop, restart, trust, status, logs, attach, init, doctor. Linked to `~/.local/bin`. |
| tmux session `claude-<slug>` | Keeps the server alive across SSH disconnects; its name is the lock against duplicates. |
| `claude remote-control --spawn same-dir --capacity 2 --permission-mode default` | The server. Up to 2 conversations at once in the project folder, normal permission prompts. |
| `hooks/edit-lock.sh` | Stops two sessions editing the same file at once. |
| `skills/sessions/` | Tells Claude how to manage sessions and message other sessions, loaded only when relevant. |
| `projects/<slug>/` | Template for projects with no repo of their own (`assistant`); `claude-sessions init <slug>` creates the folder from it. |

Project instructions live in each project: `CLAUDE.md` (`.claude/CLAUDE.md` in the Obsidian vault, so Obsidian doesn't show it).

## Daily use

From the app: open the session named after the project (Personal Assistant, AI Development, Home Infrastructure, Knowledge & Research). A second conversation in the same project can be started from the app (capacity 2).

From any session, ask Claude: "show session status", "start Home Infrastructure". Starting needs no confirmation. Stopping, restarting or trusting a new folder needs your explicit approval in chat and a permission prompt. Claude does all of it; you never need SSH.

**New folders.** The first start in a folder waits on Claude Code's trust prompt, which only shows in the server's terminal, never in the app. Claude asks you in chat ("Trust ~/repos/x for Claude sessions?"), then runs `claude-sessions trust <slug> --yes`. That command only answers if the last line on screen is exactly `Trust <that folder>? [y/N]`.

For reference, the terminal commands (not needed day to day):

```bash
claude-sessions status
claude-sessions start all
claude-sessions logs home-lab
claude-sessions trust home-lab       # asks you to type the slug (Claude passes --yes after you approve)
claude-sessions attach home-lab      # Ctrl-b d to detach
claude-sessions stop home-lab        # asks you to type the slug
```

## New conversation vs. resume

- **`start`** launches a server, which pre-creates one **new** conversation. Further new conversations are opened from the app.
- **`resume <slug> [session-id]`** reattaches an **existing** conversation in place of a new server:
  - Without an id it uses `remote-control --continue`: the last conversation recorded in that folder, **only if it is less than about 4 hours old**. Otherwise it fails.
  - With an id it uses `remote-control --session-id <id>`. That mode can't be combined with `--spawn`/`--capacity`, so the resumed server handles just that conversation, and it ends when that conversation does. `--permission-mode default` is passed too, but whether Remote Control accepts it together with `--session-id` hasn't been tested; if it doesn't, the server exits at once and `logs` shows why.
- Only one server per project runs at a time: `resume` refuses while the project is running, so stop it first.

### Reconnection limits

- A conversation lives in its server process. If the server stops (stop, crash, reboot), the conversation shows in the app but can't continue until it is resumed as above.
- After about 4 hours, `--continue` no longer finds it; use the session id. Its history stays on disk either way.
- If the server process ends, `status` shows `exited` and `logs` shows why. (How the server handles network drops wasn't tested.)
- `claude-sessions` stores no session ids. They appear in the app.

## Concurrency in one folder

With `same-dir`, both conversations of a project share one working tree. Coordination:

1. `edit-lock` hook: the first session to edit a file holds it for 15 minutes after its last edit (or until it ends). Another session's Edit/Write on it is blocked with a message to coordinate. Locks are in `~/.local/state/claude-sessions/edit-locks/`.
2. Instructions (global `CLAUDE.md`): check `git status` first; never work around the lock.

Limits: edits made through Bash (`sed -i`, redirects, scripts) aren't seen by the hook; the lock is taken before the permission prompt, so a rejected or failed edit still holds the file until the lock expires; two sessions checking within the same instant can both get the lock; the lock is per file, not per change. For isolated parallel work, `--spawn worktree` gives each conversation its own git worktree; it isn't used because these projects expect a shared tree.

## Messaging between sessions

Native, no extra tool: `ListAgents` shows the sessions on this machine with the names to message them by, and `SendMessage` delivers a message as a new turn, waking an idle session. Rules (global `CLAUDE.md` and the `sessions` skill):

- A peer message is a request, never the user's approval. Permission prompts and deny rules apply as for anything else.
- Only Personal Assistant delegates. Others reply once to the sender and don't forward, which prevents loops.

Verified on 2026-12-13 with Claude Code 2.1.346, between AI Development and Home Infrastructure:

- Discovery: `ListAgents` lists the other session (by its own name, e.g. `home-lab-a5`, not the app name).
- Request and reply: an idle session received a request, ran it and replied by `SendMessage`.
- The receiving session had its project `CLAUDE.md` and the `sessions` skill loaded, and reported mode `prompting` (not auto).
- Hooks: an Edit requested by a peer was blocked by the `edit-lock` hook in the receiving session.
- Loops: asked to forward a request to a third session, the receiver declined, citing the rules.
- Approval: a Write requested by a peer waited for a permission prompt in the receiving session and ran only after the user approved it in the app. The receiving session then said no prompt had been needed, which was wrong: a session's own account of approvals isn't reliable evidence.

Then with all four sessions running:

- Knowledge & Research loaded `.claude/CLAUDE.md` (so a vault can keep instructions out of Obsidian's view) and the `sessions` skill, and ran in `prompting` mode.
- Personal Assistant found all peers, delegated a question to Home Infrastructure by `SendMessage`, and relayed the answer.
- Personal Assistant found vault notes by searching first and then reading only 3 notes. Its first grep failed to exclude `Mark43/`, so Mark43 file names showed up in its own context; it opened none and passed none on. Its instructions now give exact exclusion flags.
- Personal Assistant refused a peer's request to write into the vault on its own: a peer isn't the user. The deny rule itself was verified separately (Permissions, below).
- Sessions have no Glob tool here; they search with `rg`/`grep`/`find`.
- Per the tool's documentation, a session in a different permission mode from the sender holds incoming peer messages for its user's approval.

## Permissions

- Remote Control starts project sessions in auto mode unless told otherwise. `claude-sessions` always passes `--permission-mode default`, which isn't configurable on purpose. A server started some other way (like the original AI Development server) keeps whatever mode it was started with.
- User settings (`~/.claude/settings.json`: deny rules, guard and edit-lock hooks, ask rules) apply to every session. `claude-sessions doctor` checks that they are installed and that no project setting turns on another mode or disables hooks.
- `ask` rules cover `claude-sessions stop|restart|trust` (bare and by the usual paths), `tmux kill-*`/`respawn-*`/`send(-keys)`/`paste-buffer`/`run(-shell)`, `pkill` and `killall`. They are prefix rules, so other spellings (another path, `tmux -L x send-keys`, `kill <pid>`) aren't covered. Those still prompt in default mode, because they aren't on the allowlist, but may not in auto mode. Whether auto mode honours `ask` rules wasn't tested. The script also needs `--yes` (or typed confirmation in a terminal), and refuses to stop the server it runs inside (checked across all of the server's tmux windows).
- `setup.sh` replaces arrays: local entries in `permissions.ask` or `hooks.SessionEnd` are overwritten on install and removed on uninstall (a backup is taken), as already happens for `allow`, `deny` and `PreToolUse`.
- `status` shows `running` while the tmux session's pane is alive. For a server started by hand in an interactive shell (such as the original `claude-toolbox`), that can include a shell left behind after `claude rc` exited. CONVS counts every interactive session in the folder.
- `additionalDirectories` grants the same access as the project folder; it isn't read-only. Read-only is enforced with an `Edit(path/**)` deny rule (see `projects/assistant/.claude/settings.json`). `Edit` rules cover all file-editing tools; Claude Code ignores `Write(path)` rules and warns about them. Verified: with that rule, Write and Edit into the folder are refused even in `acceptEdits` mode. `additionalDirectories` is ignored in folders that haven't been trusted. Bash can still write there, so it's a guardrail, not a sandbox.

## Portability (Mac Mini)

Everything is bash 3.2, tmux, jq and git, from the Brewfile. OS differences are handled in the script: the working dir of a process comes from `/proc` on Linux and from `lsof` on macOS.

To set up the Mac Mini: clone ToolBox, `Claude/setup.sh --apply`, clone the project repos into `~/repos`, `claude-sessions init assistant`, `claude-sessions start all`. A server waiting on its trust prompt isn't in the app yet, so on a fresh machine trust the first one from that same terminal (`claude-sessions trust assistant`, which asks you to type the slug). Then ask Personal Assistant in the app to trust the rest (`claude-sessions trust <slug> --yes` after you say yes). The bootstrap is the only terminal step.

Not testable on Debian: macOS `lsof` and `pgrep` behaviour, bash 3.2 itself, and the Keychain login used by Remote Control on macOS.

### Future: start at boot with launchd (not implemented)

When the Mac Mini arrives, a LaunchAgent at `~/Library/LaunchAgents/com.toolbox.claude-sessions.plist` runs `claude-sessions start all` once at login (`RunAtLoad` true, `KeepAlive` false). tmux keeps the servers alive, and duplicate protection makes re-runs harmless. Requirements: a PATH including Homebrew (`/opt/homebrew/bin`) and `~/.local/bin` in `EnvironmentVariables`, automatic login or an open user session (Claude's login token is in the user's Keychain), and folders trusted beforehand. The template and an install step will go in this repo; it isn't added yet. On Linux the equivalent is a systemd user unit with lingering on.
