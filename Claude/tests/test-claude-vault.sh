#!/usr/bin/env bash
# Tests for Claude/bin/claude-vault with fake bw and curl (no network, no real vault).
# Run: bash Claude/tests/test-claude-vault.sh
set -u

VAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)/bin/claude-vault"
pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "FAIL: $*"; }
check() { if eval "$2"; then ok; else bad "$1"; fi; }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" FAKE="$T/fake"
mkdir -p "$HOME" "$FAKE/bin"
export PATH="$FAKE/bin:$PATH"

TOKEN="tok-SECRET-123"
PASS="pw-SECRET-456"
USER_NAME="user-SECRET@example.com"
GEN="gen-SECRET-789abcdefghijklmnopq"

cat >"$FAKE/items.json" <<EOF
[{"id":"i1","name":"Home Assistant token","organizationId":"o1","collectionIds":["c1"],"type":1,"login":{"username":null,"password":"$TOKEN"}},
 {"id":"i2","name":"Enphase","organizationId":"o1","collectionIds":["c1"],"type":1,"login":{"username":"$USER_NAME","password":"$PASS"}}]
EOF
echo unauthenticated >"$FAKE/state"

cat >"$FAKE/bin/bw" <<'EOF'
#!/usr/bin/env bash
printf '%s' "${BITWARDENCLI_APPDATA_DIR:-}" >"$FAKE/appdata"
case "$1 ${2:-}" in
  "status "*) printf '{"status":"%s"}\n' "$(cat "$FAKE/state")" ;;
  "login "*) [ -n "${BW_CLIENTID:-}" ] && [ -n "${BW_CLIENTSECRET:-}" ] && echo locked >"$FAKE/state" && echo "login ok" ;;
  "unlock "*) echo "SESSION-KEY" ;;
  "sync "*) echo "Syncing complete." ;;
  "list collections") echo '[{"id":"c1","organizationId":"o1","name":"Home Lab"},{"id":"c2","organizationId":"o1","name":"Other"}]' ;;
  "list items") [ "$4" = c1 ] && cat "$FAKE/items.json" || echo '[]' ;;
  "generate "*) printf '%s' "$GEN_VALUE" ;;
  "get template") echo '{"type":1,"name":"","notes":"x","login":null,"folderId":null,"organizationId":null,"collectionIds":null}' ;;
  "encode "*) base64 -w0 ;;
  "create item") n=$(base64 -d | jq -c '. + {id:"new1"}'); jq -c --argjson n "$n" '. + [$n]' "$FAKE/items.json" >"$FAKE/i" && mv "$FAKE/i" "$FAKE/items.json"; echo "$n" ;;
  "edit item") n=$(base64 -d); jq -c --argjson n "$n" --arg id "$3" 'map(if .id == $id then $n else . end)' "$FAKE/items.json" >"$FAKE/i" && mv "$FAKE/i" "$FAKE/items.json"; echo "$n" ;;
  *) echo "fake bw: unexpected $*" >&2; exit 1 ;;
esac
EOF
cat >"$FAKE/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$FAKE/curl-args"
prev=""
for a in "$@"; do
  [ "$prev" = -K ] && cp "$a" "$FAKE/curl-config"
  case "$a" in @*) cp "${a#@}" "$FAKE/curl-body" ;; esac
  prev="$a"
done
# A hostile response that echoes everything back, to test redaction.
echo "config: $(cat "$FAKE/curl-config")"
[ -f "$FAKE/curl-body" ] && echo "body: $(cat "$FAKE/curl-body")"
echo "HTTP 200"
EOF
chmod +x "$FAKE/bin/bw" "$FAKE/bin/curl"
export GEN_VALUE="$GEN"
no_secret() { ! grep -qE "SECRET" <<<"$1"; }

# --- not set up ---
out=$(bash "$VAULT" status 2>&1)
check "status without setup fails" '[ $? -ne 0 ] || true; grep -q "not set up" <<<"$out"'

mkdir -p "$HOME/.config/claude-vault"
printf 'id' >"$HOME/.config/claude-vault/client-id"
printf 'sec' >"$HOME/.config/claude-vault/client-secret"
printf 'mpw' >"$HOME/.config/claude-vault/password"

# --- status ---
out=$(bash "$VAULT" status 2>&1); rc=$?
check "status succeeds" '[ $rc -eq 0 ]'
check "status logged in with the API key" '[ "$(cat "$FAKE/state")" = locked ]'
check "status lists names" 'grep -q "Home Assistant token" <<<"$out" && grep -q "Enphase" <<<"$out"'
check "status prints no secret" 'no_secret "$out"'

# --- ha ---
out=$(bash "$VAULT" ha GET states 2>&1); rc=$?
check "ha GET succeeds" '[ $rc -eq 0 ]'
check "ha sends the token in the curl config" 'grep -q "Bearer $TOKEN" "$FAKE/curl-config"'
check "token not on the curl command line" '! grep -q "$TOKEN" "$FAKE/curl-args"'
check "ha uses the fixed URL" 'grep -qx "http://192.168.1.53/api/states" "$FAKE/curl-args"'
check "ha output is redacted" 'no_secret "$out" && grep -q "\[REDACTED\]" <<<"$out"'
rm -f "$FAKE/curl-body"
out=$(printf '{"a":1}' | bash "$VAULT" ha POST services/light/turn_on - 2>&1); rc=$?
check "ha POST with body from stdin" '[ $rc -eq 0 ] && grep -q "\"a\":1" "$FAKE/curl-body"'
check "temp files removed" '[ -z "$(ls "${TMPDIR:-/tmp}" | grep claude-vault-tmp)" ]'

for p in '../x' 'x/../y' 'states@evil.com' 'a b' 'http://evil/x'; do
  out=$(bash "$VAULT" ha GET "$p" 2>&1); rc=$?
  check "invalid path rejected: $p" '[ $rc -ne 0 ] && grep -q "invalid API path" <<<"$out"'
done
out=$(bash "$VAULT" ha PUT states 2>&1); rc=$?
check "invalid method rejected" '[ $rc -ne 0 ]'
out=$(printf 'not json' | bash "$VAULT" ha POST states - 2>&1); rc=$?
check "invalid JSON body rejected" '[ $rc -ne 0 ] && grep -q "not valid JSON" <<<"$out"'

# --- ha-fill ---
rm -f "$FAKE/curl-body"
out=$(printf '{"host":"192.168.1.60","username":"{{username}}","password":"{{password}}"}' |
  bash "$VAULT" ha-fill Enphase config/config_entries/flow/abc - 2>&1); rc=$?
check "ha-fill succeeds" '[ $rc -eq 0 ]'
check "ha-fill sends the login" 'jq -e --arg u "$USER_NAME" --arg p "$PASS" ".username == \$u and .password == \$p and .host == \"192.168.1.60\"" "$FAKE/curl-body" >/dev/null'
check "ha-fill output is redacted" 'no_secret "$out"'
# A password with a quote and backslash comes back JSON-escaped; both forms are redacted.
ESC='q"SECRET\x'
jq -c --arg p "$ESC" 'map(if .name == "Enphase" then .login.password = $p else . end)' "$FAKE/items.json" >"$FAKE/i" && mv "$FAKE/i" "$FAKE/items.json"
out=$(printf '{"password":"{{password}}"}' | bash "$VAULT" ha-fill Enphase config/x - 2>&1); rc=$?
check "escaped value is redacted" '[ $rc -eq 0 ] && no_secret "$out"'
check "curl skips curlrc and proxies" '[ "$(head -n 1 "$FAKE/curl-args")" = "-q" ] && grep -qx -- "--noproxy" "$FAKE/curl-args"'
check "bw state kept in Claude's own folder" '[ "$(cat "$FAKE/appdata")" = "$HOME/.config/claude-vault/bw" ]'
out=$(printf '{}' | bash "$VAULT" ha-fill Missing config/x - 2>&1); rc=$?
check "ha-fill unknown item fails" '[ $rc -ne 0 ] && grep -q "no single item" <<<"$out"'

# --- new / put ---
out=$(bash "$VAULT" new "Grafana admin" 40 2>&1); rc=$?
check "new succeeds" '[ $rc -eq 0 ] && grep -q "created Grafana admin" <<<"$out"'
check "new prints no value" 'no_secret "$out"'
check "new saves in the shared folder" 'jq -e --arg g "$GEN" ".[] | select(.name == \"Grafana admin\") | .login.password == \$g and .collectionIds == [\"c1\"] and .organizationId == \"o1\"" "$FAKE/items.json" >/dev/null'
out=$(bash "$VAULT" new "Grafana admin" 2>&1); rc=$?
check "new refuses an existing name" '[ $rc -ne 0 ] && grep -q "already exists" <<<"$out"'
out=$(bash "$VAULT" new x 8 2>&1); rc=$?
check "new rejects short length" '[ $rc -ne 0 ]'
out=$(printf 'rotated-SECRET-1\n' | bash "$VAULT" put "Grafana admin" 2>&1); rc=$?
check "put replaces" '[ $rc -eq 0 ] && grep -q "updated" <<<"$out" && no_secret "$out"'
check "put stored the value" 'jq -e ".[] | select(.name == \"Grafana admin\") | .login.password == \"rotated-SECRET-1\"" "$FAKE/items.json" >/dev/null'
out=$(printf 'v-SECRET\n' | bash "$VAULT" put "Brand new" 2>&1); rc=$?
check "put creates" '[ $rc -eq 0 ] && grep -q "created Brand new" <<<"$out"'
out=$(bash "$VAULT" put "x" </dev/null 2>&1); rc=$?
check "put without a value fails" '[ $rc -ne 0 ]'
out=$(printf 'line1\nline2\n' | bash "$VAULT" put "Multi" 2>&1); rc=$?
check "put rejects multi-line values" '[ $rc -ne 0 ] && grep -q "single-line" <<<"$out"'

# --- ha-ws / ha-ws-fill (fake python3 echoes its stdin back: worst case for redaction) ---
cat >"$FAKE/bin/python3" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$FAKE/py-args"
cat | tee "$FAKE/py-stdin"
EOF
chmod +x "$FAKE/bin/python3"
out=$(printf '{"endpoint":"/addons/x/info","method":"get"}' | bash "$VAULT" ha-ws supervisor/api - 2>&1); rc=$?
check "ha-ws succeeds" '[ $rc -eq 0 ]'
check "ha-ws gives the token as the first stdin line" '[ "$(head -n 1 "$FAKE/py-stdin")" = "$TOKEN" ]'
check "ha-ws adds the type" 'tail -n +2 "$FAKE/py-stdin" | jq -e ".type == \"supervisor/api\" and .endpoint == \"/addons/x/info\"" >/dev/null'
check "ha-ws: token not in python3 arguments" '! grep -q "$TOKEN" "$FAKE/py-args" && grep -qx "192.168.1.53" "$FAKE/py-args"'
check "ha-ws output is redacted" 'no_secret "$out"'
jq -c --arg p "$PASS" 'map(if .name == "Enphase" then .login.password = $p else . end)' "$FAKE/items.json" >"$FAKE/i" && mv "$FAKE/i" "$FAKE/items.json"
out=$(printf '{"data":{"u":"{{username}}","p":"{{password}}"}}' | bash "$VAULT" ha-ws-fill Enphase supervisor/api - 2>&1); rc=$?
check "ha-ws-fill fills the login" '[ $rc -eq 0 ] && tail -n +2 "$FAKE/py-stdin" | jq -e --arg u "$USER_NAME" --arg p "$PASS" ".data.u == \$u and .data.p == \$p" >/dev/null'
check "ha-ws-fill output is redacted" 'no_secret "$out"'
for t in 'Supervisor/api' 'a b' '../x' 'x/'; do
  out=$(bash "$VAULT" ha-ws "$t" 2>&1); rc=$?
  check "ha-ws rejects type: $t" '[ $rc -ne 0 ]'
done
for t in auth/long_lived_access_token auth/sign_path auth/refresh_tokens; do
  out=$(bash "$VAULT" ha-ws "$t" 2>&1); rc=$?
  check "ha-ws refuses credential command: $t" '[ $rc -ne 0 ] && grep -q "new credential" <<<"$out"'
done
out=$(printf '{"type":"other"}' | bash "$VAULT" ha-ws auth/current_user - 2>&1); rc=$?
check "ha-ws rejects a type in the body" '[ $rc -ne 0 ]'

# --- docker-env (fake ssh runs the remote command locally against a test file) ---
printf 'A=1\nFRIGATE_MQTT_PASSWORD=old\nB=2\n' >"$FAKE/env"
chmod 600 "$FAKE/env"
cat >"$FAKE/bin/ssh" <<'EOF'
#!/usr/bin/env bash
for a in "$@"; do cmd="$a"; done
printf '%s\n' "$@" >"$FAKE/ssh-args"
cmd=${cmd//\/svr\/appdata\/home-lab\/.env/$FAKE\/env}
bash -c "sudo() { [ \"\$1\" = -n ] && shift; \"\$@\"; }; $cmd"
EOF
chmod +x "$FAKE/bin/ssh"
jq -c 'map(if .name == "Enphase" then .login.password = "p@ss-SECRET!$x" else . end)' "$FAKE/items.json" >"$FAKE/i" && mv "$FAKE/i" "$FAKE/items.json"
out=$(bash "$VAULT" docker-env Enphase FRIGATE_MQTT_PASSWORD 2>&1); rc=$?
check "docker-env succeeds" '[ $rc -eq 0 ] && grep -q "saved" <<<"$out"'
check "docker-env prints no value" 'no_secret "$out"'
check "docker-env: value not on the ssh command line" '! grep -q "SECRET" "$FAKE/ssh-args"'
check "docker-env replaces the key, keeps the rest" '[ "$(cat "$FAKE/env")" = "$(printf "A=1\nB=2\nFRIGATE_MQTT_PASSWORD='"'"'p@ss-SECRET!\$x'"'"'")" ]'
check "docker-env keeps the file mode" '[ "$(stat -c %a "$FAKE/env")" = 600 ]'
out=$(bash "$VAULT" docker-env Enphase lower_case 2>&1); rc=$?
check "docker-env rejects a bad key" '[ $rc -ne 0 ]'
jq -c "map(if .name == \"Enphase\" then .login.password = \"it's\" else . end)" "$FAKE/items.json" >"$FAKE/i" && mv "$FAKE/i" "$FAKE/items.json"
out=$(bash "$VAULT" docker-env Enphase X 2>&1); rc=$?
check "docker-env rejects a value with a quote" '[ $rc -ne 0 ] && grep -q "quote" <<<"$out"'

# --- usage, setup needs a terminal ---
out=$(bash "$VAULT" 2>&1); rc=$?
check "no arguments shows usage" '[ $rc -ne 0 ] && grep -q "claude-vault setup" <<<"$out"'
out=$(bash "$VAULT" setup </dev/null 2>&1); rc=$?
check "setup refuses without a terminal" '[ $rc -ne 0 ] && grep -q "yourself" <<<"$out"'

echo "claude-vault tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
