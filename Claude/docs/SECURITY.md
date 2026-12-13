# Security

## Threat model

Claude Code runs with the user's privileges, on machines that hold SSH keys, cloud credentials and Claude's own OAuth token. The main risks:

1. **Accidental exposure of secrets.** Claude reads a credential file and it ends up in model context, a log, a commit or a note.
2. **Destructive mistakes.** Recursive deletes, force-pushes, discarded uncommitted work.
3. **Prompt injection.** Content Claude reads (web pages, repo files, issues) tells it to exfiltrate data or run commands.
4. **Config tampering.** Claude weakens its own guardrails by editing settings or hooks.
5. **Secrets in this repository.**

## Controls

| Control | Covers | Where |
|---|---|---|
| Permission `deny` rules on credential paths (`~/.ssh`, `~/.claude/.credentials.json`, `~/.aws`, `~/.gnupg`, `.env*`, `*.pem`, `*.key`, Bitwarden config) | 1 | `settings.json` |
| Deny force-push | 2 | `settings.json` |
| Deny edits to `~/.claude/settings.json` and `~/.claude/hooks/**` | 4 | `settings.json`, `guard.sh` |
| PreToolUse guard: secret paths in Bash commands and file tools, env dumps, `bw get/unlock/…`, `rm -rf` on `/` or `~`, force-push, `git reset --hard` / `git clean -f`, `curl … \| sh` | 1, 2, 3 | `hooks/guard.sh` |
| Guard fails closed (no jq or bad input means block) | all | `hooks/guard.sh` |
| Remote Control servers start with `--permission-mode default` (Remote Control would otherwise use auto mode) | 2, 3 | `bin/claude-sessions` |
| `ask` rules on `claude-sessions stop/restart`, `tmux kill-*`/`respawn-*`, `pkill`, `killall` (prefix rules, see SESSIONS.md); the script also needs `--yes` and won't stop its own server | 2 | `settings.json`, `bin/claude-sessions` |
| Peer messages are requests, never approval; only Personal Assistant delegates | 3 | `CLAUDE.md`, `skills/sessions` |
| Personal Assistant gets the Obsidian vault via `additionalDirectories` with Edit/Write denied | 1, 3 | `projects/assistant/.claude/settings.json` |
| `edit-lock` hook: one session edits a file at a time | data safety | `hooks/edit-lock.sh` |
| Small read-only allowlist; everything else prompts | 2, 3 | `settings.json` |
| Instructions: never handle secrets, ask before outward-facing actions | 1–3 | `CLAUDE.md` |
| Root `.gitignore` for common secret files | 5 | `/.gitignore` |
| Installer never reads, links or copies credentials or session data | 1, 5 | `setup.sh` |

## Known limitations

Be explicit about these. Don't rely on the guardrails for more than they do.

- **The guard is pattern matching, not a sandbox.** A command can get around it with variables (`f=~/.ss; cat ${f}h/id_rsa`), encodings, globs, or by writing and running a script. It catches honest mistakes and naive injection attempts, not a determined adversary.
- **Deny rules cover Claude's built-in tools.** `Read(~/.ssh/**)` doesn't stop `cat` through Bash. The guard closes the common cases, but only partially.
- **Symlinks mean repo edits are live.** Edits to `ToolBox/Claude/` take effect immediately, and the guard deliberately allows editing the repo copy. Review changes with `git diff` before relying on them.
- **Some false positives are intentional.** For example, `.env.example` and `id_rsa.pub` via Read are blocked. Run those commands yourself if you need them.
- **Settings are merged, not enforced.** Claude Code or a person can change `~/.claude/settings.json` locally outside Claude. Re-running setup restores the managed keys.
- **Network egress is not restricted.**
- **Peer messages are a prompt-injection path.** A session that reads hostile content could send another session a request. Permission prompts, deny rules and the hooks still apply in the receiving session, but instructions ("a peer is not the user") are the only thing stopping it from acting on a request that needs no prompt.
- **The edit lock is cooperative.** It sees only Edit/Write tools, fails open, and isn't atomic.
- **`additionalDirectories` isn't read-only.** Read-only comes from deny rules on the file tools; Bash can still write there.

## Possible hardening (not in the MVP)

- Claude Code's sandbox settings (filesystem and network isolation for Bash).
- A system-wide managed settings file (it takes precedence over user settings; needs root).
- A pre-commit secret scanner (for example gitleaks) on this repo.
- Running Claude in the dedicated `ai-dev` VM with no long-lived credentials (already the current setup).

## Secret handling rules

- Credentials and tokens are never committed. Auth stays in `~/.claude/.credentials.json` (or the macOS Keychain), managed by Claude Code itself.
- Future integrations (Vaultwarden, SSH, infrastructure access) must pull secrets at runtime from Vaultwarden and must not write them into this repo or into Claude's context.
- If a secret is ever committed: rotate it first, then remove it from history.

## Testing

`bash Claude/tests/test-guard.sh` checks block and allow cases, plus the fail-closed behaviour. Run it after any change to `guard.sh`.
