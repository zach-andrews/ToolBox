#!/usr/bin/env bash
# Offline tests for Claude/bin/claude-sessions: config parsing, argument and
# approval handling. Starts nothing; uses a throwaway config and tmux socket.
# Run: bash Claude/tests/test-sessions.sh
set -u

CS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)/bin/claude-sessions"
T="$(mktemp -d)"
trap 'tmux -L cs-test kill-server 2>/dev/null; rm -rf "$T"' EXIT
mkdir -p "$T/conf" "$T/proj" "$T/bin"
cat >"$T/conf/sessions.conf" <<CONF
# comment
alpha|Alpha Project|$T/proj
beta|Beta|~/does-not-exist-cs-test
gamma|Gamma|$T/missing
CONF
echo 'beta|Beta Local|'"$T/proj" >"$T/conf/sessions.local.conf"
# tmux shim: a private server, so real sessions are never seen or touched.
# CS_TEST_HIDE=1 makes has-session fail, simulating two concurrent starts.
cat >"$T/bin/tmux" <<SHIM
#!/bin/sh
[ "\${CS_TEST_HIDE:-}" = 1 ] && [ "\$1" = has-session ] && exit 1
exec $(command -v tmux) -L cs-test "\$@"
SHIM
chmod +x "$T/bin/tmux"
export PATH="$T/bin:$PATH" CLAUDE_SESSIONS_CONF="$T/conf/sessions.conf"

pass=0
fail=0
check() { # check <label> <expected rc: 0|nonzero> <grep pattern|-> <cmd...>
  local label="$1" want="$2" pat="$3" out rc
  shift 3
  out="$("$@" </dev/null 2>&1)"
  rc=$?
  if { [ "$want" = 0 ] && [ $rc -eq 0 ]; } || { [ "$want" = nonzero ] && [ $rc -ne 0 ]; }; then
    if [ "$pat" = - ] || printf '%s' "$out" | grep -qE -- "$pat"; then pass=$((pass + 1)); return; fi
  fi
  fail=$((fail + 1))
  echo "FAIL: $label (rc=$rc)"; printf '%s\n' "$out" | sed 's/^/    /'
}

check "usage without args"          nonzero 'claude-sessions status' bash "$CS"
check "help"                        0       'resume <slug>'          bash "$CS" --help
check "status lists projects"       0       'alpha +Alpha Project'   bash "$CS" status
check "local conf overrides slug"   0       'beta +Beta Local'       bash "$CS" status
check "unknown slug"                nonzero 'unknown project'        bash "$CS" logs nope
check "invalid slug rejected"       nonzero 'invalid slug'           bash "$CS" logs 'a;b'
check "stop when not running"       nonzero 'not running'            bash "$CS" stop alpha --yes
check "bad session id rejected"     nonzero 'invalid session id'     bash "$CS" resume alpha 'x;rm'
check "unknown command"             nonzero -                        bash "$CS" frobnicate

# A fake running server: tmux session claude-alpha running sleep.
tmux new-session -d -s claude-alpha -c "$T/proj" 'sleep 300'
check "duplicate start refused"     nonzero 'already running'        bash "$CS" start alpha
check "duplicate resume refused"    nonzero 'already running'        bash "$CS" resume alpha
check "status shows running"        0       'alpha .*running'        bash "$CS" status
check "stop without --yes refused"  nonzero 'explicit approval'      bash "$CS" stop alpha
check "restart without --yes"       nonzero 'explicit approval'      bash "$CS" restart alpha
check "logs works"                  0       -                        bash "$CS" logs alpha 5
check "resume needs folder"         nonzero 'does not exist'         bash "$CS" resume gamma

# Race: has-session misses the running server; launch must not replace it.
before="$(tmux list-panes -t =claude-alpha: -F '#{pane_pid}')"
mkdir -p "$T/conf2"
echo "alpha|Alpha Project|$T/proj" >"$T/conf2/sessions.conf"
printf '#!/bin/sh\nsleep 300\n' >"$T/bin/claude"; chmod +x "$T/bin/claude" # never the real claude
CS_TEST_HIDE=1 CLAUDE_SESSIONS_CONF="$T/conf2/sessions.conf" bash "$CS" start all >"$T/race.out" 2>&1
after="$(tmux list-panes -t =claude-alpha: -F '#{pane_pid}')"
if [ "$before" = "$after" ] && grep -q 'alpha: could not create tmux session' "$T/race.out"; then
  pass=$((pass + 1))
else
  fail=$((fail + 1)); echo "FAIL: start all replaced a running server ($before -> $after)"; sed 's/^/    /' "$T/race.out"
fi

# Self-protection: a command run from inside the server's own pane is refused
# even with --yes.
tmux new-session -d -s claude-beta -c "$T/proj" "bash $CS stop beta --yes >$T/self.out 2>&1; sleep 300"
sleep 1
if grep -q 'refusing' "$T/self.out" && tmux has-session -t =claude-beta 2>/dev/null; then
  pass=$((pass + 1))
else
  fail=$((fail + 1)); echo "FAIL: self-stop not refused"; sed 's/^/    /' "$T/self.out"
fi
# ...also from a second window of the same tmux session.
tmux new-window -t =claude-beta: "bash $CS stop beta --yes >$T/self2.out 2>&1; sleep 300"
sleep 1
if grep -q 'refusing' "$T/self2.out" && tmux has-session -t =claude-beta 2>/dev/null; then
  pass=$((pass + 1))
else
  fail=$((fail + 1)); echo "FAIL: self-stop from second window not refused"; sed 's/^/    /' "$T/self2.out"
fi

check "trust: not waiting"          nonzero 'not waiting'            bash "$CS" trust alpha --yes

check "stop with --yes"             0       'stopped'                bash "$CS" stop alpha --yes

# trust: a fake server that shows Claude Code's trust prompt and reads the answer.
tmux new-session -d -s claude-alpha -c "$T/proj" \
  "printf 'Trust %s? [y/N] ' '$T/proj'; read a; echo \"answer=\$a\"; sleep 300"
sleep 1
check "trust without --yes refused" nonzero 'explicit approval'      bash "$CS" trust alpha
check "trust with --yes"            0       'trusted'                bash "$CS" trust alpha --yes
check "trust sent y"                0       'answer=y'               bash "$CS" logs alpha 5
check "trust: unknown project"      nonzero 'unknown project'        bash "$CS" trust nope --yes
tmux kill-session -t =claude-alpha
check "gone after stop"             nonzero 'not running'            bash "$CS" logs alpha

# Dead pane is cleared by start (claude replaced by a stub that exits at once).
printf '#!/bin/sh\nexit 3\n' >"$T/bin/claude"; chmod +x "$T/bin/claude"
check "start reports early exit"    nonzero 'exited straight away'   bash "$CS" start alpha
check "status shows exited"         0       'alpha .*exited'         bash "$CS" status
check "start clears exited server"  nonzero 'previous server exited' bash "$CS" start alpha

echo "claude-sessions tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
