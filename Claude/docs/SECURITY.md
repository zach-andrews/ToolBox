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
| PreToolUse guard: secret paths in Bash commands and file tools, env dumps, `bw get/unlock/…`, `rm -rf` on `/` or `~`, force-push, `git reset --hard` / `git clean -f`, `curl … \| sh`, Vaultwarden data and container (the names `vaultwarden`, `bitwardenrs`, `vw-data` in a path or glob, as an argument to file-reading or copying commands, or with `docker exec/cp/inspect/export/commit/attach/debug/diff`; the data directory `bitwarden/`), `docker compose config/convert` without `--quiet` | 1, 2, 3 | `hooks/guard.sh` |
| Mentions vs. access: before matching, the guard strips text that is provably data (quoted-delimiter heredoc bodies on `cat`/`tee`, literal `echo`/`printf` arguments, literal `git commit -m` messages), but only when the whole command is on a strict allowlist. Anything else is checked in full, as before. | 1 | `hooks/guard.sh` (`STRIP_AWK`) |
| Guard fails closed (no jq or bad input means block) | all | `hooks/guard.sh` |
| Sessions run in auto mode (autonomy is a goal); the auto-mode classifier reviews each action, and the guard, deny and ask rules still apply | 2, 3 | `settings.json`, `bin/claude-sessions` |
| `ask` rules on `claude-sessions stop/restart`, `tmux kill-*`/`respawn-*`, `pkill`, `killall` (prefix rules, see SESSIONS.md); the script also needs `--yes` and won't stop its own server | 2 | `settings.json`, `bin/claude-sessions` |
| Peer messages are requests, never approval; only Personal Assistant delegates | 3 | `CLAUDE.md`, `skills/sessions` |
| Personal Assistant gets the Obsidian vault via `additionalDirectories` with an `Edit` deny rule (covers all file-editing tools) | 1, 3 | `.claude/settings.json` in the `assistant` repo |
| `edit-lock` hook: one session edits a file at a time | data safety | `hooks/edit-lock.sh` |
| Small read-only allowlist (matters only outside auto mode) | 2, 3 | `settings.json` |
| Instructions: never handle secrets, ask before outward-facing actions | 1–3 | `CLAUDE.md` |
| Root `.gitignore` for common secret files | 5 | `/.gitignore` |
| Installer never reads, links or copies credentials or session data | 1, 5 | `setup.sh` |

## Known limitations

Be explicit about these. Don't rely on the guardrails for more than they do.

- **The guard is pattern matching, not a sandbox.** A command can get around it with variables (`f=~/.ss; cat ${f}h/id_rsa`), encodings, globs, or by writing and running a script. It catches honest mistakes and naive injection attempts, not a determined adversary.
- **Deny rules cover Claude's built-in tools.** `Read(~/.ssh/**)` doesn't stop `cat` through Bash. The guard closes the common cases, but only partially.
- **Symlinks mean repo edits are live.** Edits to `ToolBox/Claude/` take effect immediately, and the guard deliberately allows editing the repo copy. Review changes with `git diff` before relying on them.
- **Some false positives are intentional.** For example, `.env.example` and `id_rsa.pub` via Read are blocked. To write about secrets, use the Write/Edit tools, a quoted heredoc to `cat`, or a literal `echo`/`git commit -m`.
- **Naming Vaultwarden is allowed; touching its data is not** (since 2026-12-20). Blocking the bare word stopped routine work (finding the server's address, `grep` in notes, checking the container), so `grep`, `curl`, `docker ps/logs/restart/up` with the name now pass. Still blocked: the name in a path or glob, as an argument to `cat`/`cp`/`tar`/`sqlite3`/`ls`/`cd`/`find` and similar, and `docker(-compose) exec/cp/inspect/run/...` on the container (use `docker compose ps` for health, not `inspect`). Gaps: a command not on that list given a relative name passes (`grep -r x vaultwarden`, `python3 -c` opening `./vaultwarden`), as does `podman`, as with any scripted access (first point). Known false positives: the upstream repo name `dani-garcia/vaultwarden`, and `find … -exec grep … vaultwarden`.
- **Data stripping is deliberately narrow.** It applies only when every command on the line is `cat`, `tee`, `echo`, `printf` (no options) or `mkdir` (writers), or only `git [-C dir] commit|add|status` (never both on one line: git runs programs from its config). There must be no `$`, backticks, pipes, subshells, functions, globs or odd heredoc delimiters, and no writes to files something runs later (`.git/`, shell rc files, `.envrc`, `.claude/`, `.mcp.json`, autostart). Four rounds of adversarial review (December 2026) found and closed same-command bypasses: here-strings, partly quoted delimiters, function redefinition, `printf -v` with array subscripts, git aliases and fsmonitor, glob and case tricks. Writing a script and running it in a *later* call remains possible, as with the Write tool (see the first point).
- **Stripping runs in awk with a 256 KB cap** (larger input is checked in full) and is linear: a 250 KB heredoc takes about 0.2 s (mawk) or 1.3 s (busybox awk). macOS awk is untested.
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

- Machine-generated service secrets go through `bin/claude-secret`, a reviewed exception to the guard: it writes a new value straight to its destination and never prints it. Its sources and destinations are fixed in the script; adding one needs the user's approval.
- Credentials and tokens are never committed. Auth stays in `~/.claude/.credentials.json` (or the macOS Keychain), managed by Claude Code itself.
- Claude's other secrets live in Bitwarden cloud, in the shared folder "Home Lab" of the user's free organization (also named Home Lab); Claude's own Bitwarden account can see only that folder (decision in the Obsidian project note). `bin/claude-vault` is the reviewed exception to the guard: it fetches an item and sends it only to a destination fixed in the script, or saves a generated or piped-in value as an item, and never prints a value (values it used are also removed from responses, raw and JSON-escaped). Values reach other programs only through environment variables, stdin or private temp files, never a command line; curl ignores `~/.curlrc` and proxies. Its `bw` state is separate (`~/.config/claude-vault/bw`). The user stores Claude's API key and master password with `claude-vault setup` in `~/.config/claude-vault` (mode 600), which the guard and a deny rule block, as are the script's temp directories and direct `bw get/unlock/list/login`. Adding a destination is a code change the user approves. Destinations today: the Home Assistant REST API (`ha`, `ha-fill`) and WebSocket API (`ha-ws`, `ha-ws-fill`, a small python3 standard-library client; the token goes to it on stdin) at 192.168.1.53, and the home-lab compose variables file on the Docker VM (`docker-env`, via `ssh zach@docker sudo -n`, value on stdin), the monitoring stack's variables file on the monitoring VM (`garmin-env`: only the "Garmin Connect" item, as `GARMINCONNECT_EMAIL` and `GARMINCONNECT_BASE64_PASSWORD`, via `ssh zach@monitoring sudo -n`, value on stdin), and the router's local web API at 192.168.1.1 with the "Router admin" login (`router-devices` reads the DHCP pool, reservations and devices; `router-reserve` adds one DHCP reservation after checking the IP and MAC are free; `router-dns` shows the DNS servers DHCP hands out, or sets one or two custom IPv4 addresses (the pool's list and the bridge's `EnableCustomDNS` switch, in one request like the router's DHCP page), or `auto` to go back to the router's default, and prints the undo; none of them deletes or changes anything else; it logs out when done), and Slack (workspace zj0, one private app): `slack` lists, creates, renames and archives (only with `--yes`) public channels with the user token, which is used only from here, and posts with the bot token, which can only post; `slack-env` and `slack-nas` copy the bot token to the monitoring VM's variables file and to the NAS (root-only file), value on stdin. `ha-ws` refuses commands that return a new credential (`auth/long_lived_access_token`, `auth/sign_path`, `auth/refresh_tokens`), since redaction can't catch those.
- Residual risks: the Home Assistant token is an admin token, so `ha-ws` can do anything an admin can, including reading back values written earlier (for example app options filled in by `ha-ws-fill` show up in clear in a later `supervisor/api` info call: redaction only covers values used in the same call); an allow-list of command types would be stricter. Values written by `docker-env` can be read on the Docker VM by anyone with access there (`sudo`, `docker inspect` or `docker exec … env` on other containers pass the guard); the same goes for `garmin-env` on the monitoring VM, where base64 is only an encoding the fetcher expects, not encryption. Values a service echoes in a reformatted way (for example a Python repr in an error) can slip past redaction. anyone who can run commands as the user on ai-dev can use those stored credentials (as with the SSH keys there); a Home Assistant API call made through the script can still change Home Assistant; `bw` subcommands not in the guard's list (`create`, `edit`, `delete`) need an unlocked session, which only the script has; Home Assistant is reached over plain `http://` and `ws://` on the LAN, so the token and filled-in logins cross the home network unencrypted; the router login is an admin login, so a mistake in the script could change any router setting (the script only sends the reservation Add and the DHCP DNS settings; there is no general router command), and pointing DHCP DNS at a host that is down or wrong breaks name lookups for the whole LAN until it is undone (`router-dns` prints the undo command), the router's certificate is self-signed so it is not verified (`curl -k`, LAN only), `router-devices` prints device names that any LAN device chooses itself (treat them as untrusted text), and `router-reserve` only checks that an IP is not reserved, not that it is free of a current lease; the guard's usual limits apply (globs like `~/.config/claude-*/` pass).
- Integrations must pull secrets at runtime this way and must not write them into this repo or into Claude's context.
- If a secret is ever committed: rotate it first, then remove it from history.

## Testing

`bash Claude/tests/test-claude-vault.sh` tests the script with fake `bw` and `curl` (no network, 128 checks). `bash Claude/tests/test-guard.sh` checks block and allow cases (288, including every bypass found in review), the fail-closed behaviour and large-input timing. `GUARD=<path>` tests a candidate without installing it. Because `guard.sh` is symlinked, edits in the repo are live immediately: develop guard changes in a copy, test with `GUARD=`, get the `reviewer` agent's verdict, then copy it in.
