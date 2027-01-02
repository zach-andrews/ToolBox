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
RPASS="rt-SECRET-&+x"

cat >"$FAKE/items.json" <<EOF
[{"id":"i1","name":"Home Assistant token","organizationId":"o1","collectionIds":["c1"],"type":1,"login":{"username":null,"password":"$TOKEN"}},
 {"id":"i2","name":"Enphase","organizationId":"o1","collectionIds":["c1"],"type":1,"login":{"username":"$USER_NAME","password":"$PASS"}},
 {"id":"i3","name":"Router admin","organizationId":"o1","collectionIds":["c1"],"type":1,"login":{"username":"admin","password":"$RPASS"}}]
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
printf '%s\n' "$@" >>"$FAKE/curl-args-all"
prev=""
for a in "$@"; do
  [ "$prev" = -K ] && cp "$a" "$FAKE/curl-config"
  case "$a" in @*) cp "${a#@}" "$FAKE/curl-body" ;; esac
  [ "$prev" = --data-binary ] && case "$a" in @*) ;; *) printf '%s' "$a" >"$FAKE/curl-data" ;; esac
  prev="$a"
done
# Fake router (https://192.168.1.1): login, cgi_get, cgi_set, logout.
url=""; o=""; w=""; prev=""
for a in "$@"; do
  case "$prev" in -o) o="$a" ;; -w) w="$a" ;; esac
  case "$a" in http*) echo "$a" >>"$FAKE/url-log" ;; esac
  case "$a" in https://192.168.1.1/*) url="$a" ;; esac
  prev="$a"
done
if [ -n "$url" ]; then
  code=200; body=""
  case "$url" in
    */cgi/cgi_action) [ "$(cat "$FAKE/curl-body")" = "username=admin&password=$ROUTER_PW" ] || code=444 ;;
    */cgi/cgi_action\?Action=Logout) echo logout >>"$FAKE/router-log" ;;
    *StaticAddress) body=$(awk -F'\t' '{printf "%s{\"Param\":[{\"ParamName\":\"Yiaddr\",\"ParamValue\":\"%s\"},{\"ParamName\":\"Chaddr\",\"ParamValue\":\"%s\"}]}", (NR>1?",":""), $1, $2}' "$FAKE/res"); body="{\"Objects\":[$body]}" ;;
    *Device.Hosts.Host*) body="{\"Objects\":[{\"Param\":[{\"ParamName\":\"IPAddress\",\"ParamValue\":\"192.168.1.9\"},{\"ParamName\":\"HostName\",\"ParamValue\":\"$ROUTER_PW\"}]}]}" ;;
    *X_AXON_DHCPv4ServerState*) body="{\"Objects\":[{\"Param\":[{\"ParamName\":\"EnableCustomDNS\",\"ParamValue\":\"$(cat "$FAKE/dnsmode")\"}]}]}" ;;
    *Device.IP.Interface.1.*) body='{"Objects":[{"Param":[{"ParamName":"IPv6Enable","ParamValue":"0"}]}]}' ;;
    *Pool.1.*) body="{\"Objects\":[{\"ObjName\":\"Device.DHCPv4.Server.Pool.1.\",\"Param\":[{\"ParamName\":\"X_AXON_EnableReservation\",\"ParamValue\":\"$(cat "$FAKE/res-on")\"},{\"ParamName\":\"MinAddress\",\"ParamValue\":\"192.168.1.2\"},{\"ParamName\":\"DNSServers\",\"ParamValue\":\"$(cat "$FAKE/dns")\"}]}]}" ;;
    */cgi/cgi_set) cp "$FAKE/curl-data" "$FAKE/set-body"
      # Like the real router: without EnableCustomDNS, the pool's list is regenerated.
      case "$(cat "$FAKE/set-body")" in *EnableCustomDNS=*)
        if [ ! -f "$FAKE/set-noop" ]; then
          case "$(cat "$FAKE/set-body")" in *EnableCustomDNS=true*) echo 1 >"$FAKE/dnsmode" ;; *) echo 0 >"$FAKE/dnsmode" ;; esac
          case "$(cat "$FAKE/set-body")" in *DNSServers=*) sed -n 's/.*Pool.1&Operation=Modify&DNSServers=\([0-9.,]*\),Object=.*/\1/p' "$FAKE/set-body" >"$FAKE/dns" ;; esac
          [ "$(cat "$FAKE/dnsmode")" = 1 ] || echo "192.168.1.1,205.171.2.65" >"$FAKE/dns"
        fi
        if [ -n "$o" ]; then : >"$o"; fi; [ -n "$w" ] && printf 200; exit 0 ;; esac
      ip=$(sed -n 's/.*Yiaddr=\([^&]*\).*/\1/p' "$FAKE/set-body"); mac=$(sed -n 's/.*Chaddr=\([^&]*\).*/\1/p' "$FAKE/set-body")
      [ -f "$FAKE/set-noop" ] || printf '%s\t%s\n' "$ip" "$mac" >>"$FAKE/res" ;;
  esac
  if [ -n "$o" ]; then printf '%s' "$body" >"$o"; else printf '%s' "$body"; fi
  [ -n "$w" ] && printf '%s' "$code"
  exit 0
fi
# Fake Slack: answers 200 with "ok", and echoes the token like a hostile server.
for a in "$@"; do case "$a" in https://slack.com/api/*)
  echo "${a#https://slack.com/api/}" >>"$FAKE/slack-log"
  tok=$(sed -n 's/.*Bearer \([^"]*\)".*/\1/p' "$FAKE/curl-config"); echo "$tok" >"$FAKE/slack-tok"
  if [ -f "$FAKE/slack-fail" ]; then echo "{\"ok\":false,\"error\":\"not_authorized\",\"echo\":\"$tok\"}"; exit 0; fi
  echo "{\"ok\":true,\"echo\":\"$tok\",\"channel\":{\"id\":\"C9\",\"name\":\"health\"},\"channels\":[{\"id\":\"C1\",\"name\":\"unraid\"},{\"id\":\"C2\",\"name\":\"ombi\"}]}"
  exit 0 ;;
esac; done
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

# --- garmin-env (same fake ssh, monitoring VM path) ---
GPW="garmin-SECRET-pw!"
printf 'A=1\nGARMINCONNECT_EMAIL=old\n' >"$FAKE/env"
chmod 600 "$FAKE/env"
cat >"$FAKE/bin/ssh" <<'EOF'
#!/usr/bin/env bash
for a in "$@"; do cmd="$a"; done
printf '%s\n' "$@" >"$FAKE/ssh-args"
cmd=${cmd//\/opt\/monitoring\/.env/$FAKE\/env}
bash -c "sudo() { [ \"\$1\" = -n ] && shift; \"\$@\"; }; $cmd"
EOF
out=$(bash "$VAULT" garmin-env 2>&1); rc=$?
check "garmin-env needs the item" '[ $rc -ne 0 ] && grep -q "no single item" <<<"$out"'
jq -c --arg u "$USER_NAME" --arg p "$GPW" '. + [{"id":"i9","name":"Garmin Connect","organizationId":"o1","collectionIds":["c1"],"type":1,"login":{"username":$u,"password":$p}}]' "$FAKE/items.json" >"$FAKE/i" && mv "$FAKE/i" "$FAKE/items.json"
out=$(bash "$VAULT" garmin-env 2>&1); rc=$?
check "garmin-env succeeds" '[ $rc -eq 0 ] && grep -q "saved" <<<"$out"'
check "garmin-env prints no value" 'no_secret "$out"'
check "garmin-env: values not on the ssh command line" '! grep -q "SECRET" "$FAKE/ssh-args" && ! grep -q "$(printf %s "$GPW" | base64)" "$FAKE/ssh-args"'
check "garmin-env writes to the monitoring VM" 'grep -qx "zach@monitoring" "$FAKE/ssh-args"'
check "garmin-env writes email and base64 password" '[ "$(cat "$FAKE/env")" = "$(printf "A=1\nGARMINCONNECT_EMAIL='"'"'%s'"'"'\nGARMINCONNECT_BASE64_PASSWORD='"'"'%s'"'"'" "$USER_NAME" "$(printf %s "$GPW" | base64)")" ]'

# --- influx-env (same fake ssh, monitoring VM path) ---
printf 'A=1\nINFLUXDB_GRAFANA_PASSWORD=old\n' >"$FAKE/env"
out=$(bash "$VAULT" influx-env 2>&1); rc=$?
check "influx-env needs the items" '[ $rc -ne 0 ] && ! grep -q INFLUXDB_ADMIN "$FAKE/env"'
n=20
for u in admin garmin grafana homeassistant; do
  n=$((n + 1))
  jq -c --arg id "i$n" --arg nm "InfluxDB $u" --arg p "influx-SECRET-$u" '. + [{"id":$id,"name":$nm,"organizationId":"o1","collectionIds":["c1"],"type":1,"login":{"username":null,"password":$p}}]' "$FAKE/items.json" >"$FAKE/i" && mv "$FAKE/i" "$FAKE/items.json"
done
out=$(bash "$VAULT" influx-env 2>&1); rc=$?
check "influx-env succeeds" '[ $rc -eq 0 ] && [ "$(grep -c saved <<<"$out")" = 4 ]'
check "influx-env prints no value" 'no_secret "$out" && ! grep -q "influx-SECRET" <<<"$out"'
check "influx-env: values not on the ssh command line" '! grep -q "SECRET" "$FAKE/ssh-args"'
check "influx-env writes the four keys, keeps the rest" '[ "$(cat "$FAKE/env")" = "$(printf "A=1\nINFLUXDB_ADMIN_PASSWORD='"'"'influx-SECRET-admin'"'"'\nINFLUXDB_GARMIN_PASSWORD='"'"'influx-SECRET-garmin'"'"'\nINFLUXDB_GRAFANA_PASSWORD='"'"'influx-SECRET-grafana'"'"'\nINFLUXDB_HA_PASSWORD='"'"'influx-SECRET-homeassistant'"'"'")" ]'

# --- slack ---
BOT="xoxb-1-SECRET"; USR="xoxp-1-SECRET"
out=$(bash "$VAULT" slack channels 2>&1); rc=$?
check "slack needs the item" '[ $rc -ne 0 ] && grep -q "no single item" <<<"$out" && [ ! -f "$FAKE/slack-log" ]'
jq -c --arg b "$BOT" --arg u "$USR" '. + [{"id":"s1","name":"Slack bot token","login":{"password":$b}},{"id":"s2","name":"Slack user token","login":{"password":$u}}]' "$FAKE/items.json" >"$FAKE/i" && mv "$FAKE/i" "$FAKE/items.json"
rm -f "$FAKE/curl-args-all"
out=$(bash "$VAULT" slack channels 2>&1); rc=$?
check "slack channels lists" '[ $rc -eq 0 ] && grep -qx "#unraid  C1" <<<"$out" && no_secret "$out" && [ "$(cat "$FAKE/slack-tok")" = "$USR" ]'
out=$(bash "$VAULT" slack create health 2>&1); rc=$?
check "slack create" '[ $rc -eq 0 ] && jq -e ".name == \"health\"" "$FAKE/curl-body" >/dev/null && no_secret "$out"'
out=$(bash "$VAULT" slack rename unraid home-alerts 2>&1); rc=$?
check "slack rename uses the channel ID" '[ $rc -eq 0 ] && jq -e ". == {channel: \"C1\", name: \"home-alerts\"}" "$FAKE/curl-body" >/dev/null'
rm -f "$FAKE/slack-log"
out=$(bash "$VAULT" slack archive ombi 2>&1); rc=$?
check "slack archive needs --yes" '[ $rc -ne 0 ] && grep -q -- "--yes" <<<"$out" && [ ! -f "$FAKE/slack-log" ]'
out=$(bash "$VAULT" slack archive ombi --yes 2>&1); rc=$?
check "slack archive" '[ $rc -eq 0 ] && jq -e ". == {channel: \"C2\"}" "$FAKE/curl-body" >/dev/null && grep -qx conversations.archive "$FAKE/slack-log"'
rm -f "$FAKE/slack-log"
out=$(bash "$VAULT" slack archive missing --yes 2>&1); rc=$?
check "slack archive of an unknown channel stops" '[ $rc -ne 0 ] && ! grep -q archive\$ "$FAKE/slack-log"'
out=$(printf 'hi "there"\nline 2' | bash "$VAULT" slack post health 2>&1); rc=$?
check "slack post uses the bot token" '[ $rc -eq 0 ] && [ "$(cat "$FAKE/slack-tok")" = "$BOT" ] && jq -e ". == {channel: \"#health\", text: \"hi \\\"there\\\"\nline 2\"}" "$FAKE/curl-body" >/dev/null'
check "slack tokens not on a curl command line" '[ -s "$FAKE/curl-args-all" ] && ! grep -q "SECRET" "$FAKE/curl-args-all"'
touch "$FAKE/slack-fail"
out=$(bash "$VAULT" slack create x 2>&1); rc=$?
check "slack error is reported" '[ $rc -ne 0 ] && grep -q "not_authorized" <<<"$out" && no_secret "$out"'
rm -f "$FAKE/slack-fail"
for bad in "#health" "A" "a b" "x&y=1"; do
  out=$(bash "$VAULT" slack create "$bad" 2>&1); rc=$?
  check "slack rejects name: $bad" '[ $rc -ne 0 ] && grep -q "invalid channel name" <<<"$out"'
done
printf 'A=1\n' >"$FAKE/env"
out=$(bash "$VAULT" slack-env 2>&1); rc=$?
check "slack-env writes only the bot token" '[ $rc -eq 0 ] && [ "$(cat "$FAKE/env")" = "$(printf "A=1\nSLACK_BOT_TOKEN='"'"'%s'"'"'" "$BOT")" ] && no_secret "$out" && ! grep -q SECRET "$FAKE/ssh-args"'

# --- router ---
export ROUTER_PW="$RPASS"
printf '192.168.1.13\t00:17:88:69:96:A4\n' >"$FAKE/res"; echo 1 >"$FAKE/res-on"; echo 192.168.1.1 >"$FAKE/dns"; echo 0 >"$FAKE/dnsmode"
rm -f "$FAKE/router-log" "$FAKE/url-log" "$FAKE/curl-args-all"
out=$(bash "$VAULT" router-devices 2>&1); rc=$?
check "router-devices succeeds" '[ $rc -eq 0 ] && grep -q "00:17:88:69:96:A4" <<<"$out"'
check "router-devices output is redacted" 'no_secret "$out" && grep -q "\[REDACTED\]" <<<"$out"'
check "router password not on any curl command line" '[ -s "$FAKE/curl-args-all" ] && ! grep -qF "$RPASS" "$FAKE/curl-args-all"'
check "router logs out" 'grep -q logout "$FAKE/router-log"'
check "router only talks to 192.168.1.1" '[ -s "$FAKE/url-log" ] && ! grep -qv "^https://192.168.1.1/" "$FAKE/url-log"'
out=$(bash "$VAULT" router-reserve BC:24:11:7B:8E:F0 192.168.1.53 2>&1); rc=$?
check "router-reserve adds a reservation" '[ $rc -eq 0 ] && grep -qx "192.168.1.53	bc:24:11:7b:8e:f0" "$FAKE/res"'
check "router-reserve sends only the Add" '[ "$(cat "$FAKE/set-body")" = "Object=Device.DHCPv4.Server.Pool.1.StaticAddress&Operation=Add&Enable=true&Yiaddr=192.168.1.53&Chaddr=bc:24:11:7b:8e:f0" ]'
n=$(wc -l <"$FAKE/res")
out=$(bash "$VAULT" router-reserve aa:bb:cc:dd:ee:ff 192.168.1.13 2>&1); rc=$?
check "router-reserve refuses a taken IP" '[ $rc -ne 0 ] && grep -q "already reserved" <<<"$out" && [ "$(wc -l <"$FAKE/res")" = "$n" ]'
rm -f "$FAKE/router-log"
out=$(bash "$VAULT" router-reserve 00:17:88:69:96:a4 192.168.1.60 2>&1); rc=$?
check "router-reserve refuses a taken MAC (router lists it uppercase)" '[ $rc -ne 0 ] && grep -q "already has" <<<"$out" && [ "$(wc -l <"$FAKE/res")" = "$n" ]'
check "router logs out after a refusal" 'grep -q logout "$FAKE/router-log"'
nl=$'\n'
for bad in "zz|192.168.1.60" "aa:bb:cc:dd:ee:ff|10.0.0.5" "aa:bb:cc:dd:ee:ff|192.168.1.1" "aa:bb:cc:dd:ee:ff|192.168.1.60&Operation=Del" "aa:bb:cc:dd:ee:ff&x=1|192.168.1.60" \
  "aa:bb:cc:dd:ee:ff${nl}&Operation=Del|192.168.1.60" "aa:bb:cc:dd:ee:ff|192.168.1.60${nl}&Object=Device.X&Operation=Del"; do
  rm -f "$FAKE/set-body"
  out=$(bash "$VAULT" router-reserve "${bad%%|*}" "${bad#*|}" 2>&1); rc=$?
  check "router-reserve rejects bad input: ${bad//$nl/\\n}" '[ $rc -ne 0 ] && [ ! -f "$FAKE/set-body" ] && [ "$(wc -l <"$FAKE/res")" = "$n" ]'
done
echo 0 >"$FAKE/res-on"; rm -f "$FAKE/router-log"
out=$(bash "$VAULT" router-reserve aa:bb:cc:dd:ee:ff 192.168.1.60 2>&1); rc=$?
check "router-reserve refuses when reservations are off" '[ $rc -ne 0 ] && grep -q "switched off" <<<"$out"'
check "router logs out when reservations are off" 'grep -q logout "$FAKE/router-log"'
echo 1 >"$FAKE/res-on"; touch "$FAKE/set-noop"; rm -f "$FAKE/router-log"
out=$(bash "$VAULT" router-reserve aa:bb:cc:dd:ee:ff 192.168.1.60 2>&1); rc=$?
check "router-reserve notices when the add did not stick" '[ $rc -ne 0 ] && grep -q "not in its list" <<<"$out"'
check "router logs out when the add did not stick" 'grep -q logout "$FAKE/router-log"'
rm -f "$FAKE/set-noop"; : >"$FAKE/res"
out=$(bash "$VAULT" router-reserve aa:bb:cc:dd:ee:01 192.168.1.61 2>&1); rc=$?
check "router-reserve works with no reservations yet" '[ $rc -eq 0 ] && grep -qx "192.168.1.61	aa:bb:cc:dd:ee:01" "$FAKE/res"'
rm -f "$FAKE/set-noop"
echo "192.168.1.1,205.171.2.65" >"$FAKE/dns"; echo 0 >"$FAKE/dnsmode"; rm -f "$FAKE/set-body" "$FAKE/router-log"
out=$(bash "$VAULT" router-dns 2>&1); rc=$?
check "router-dns shows the DNS servers and mode" '[ $rc -eq 0 ] && grep -qx "DNSServers	192.168.1.1,205.171.2.65" <<<"$out" && grep -qx "EnableCustomDNS	0" <<<"$out" && [ ! -f "$FAKE/set-body" ]'
check "router-dns logs out" 'grep -q logout "$FAKE/router-log"'
out=$(bash "$VAULT" router-dns 192.168.1.32 2>&1); rc=$?
check "router-dns sets custom DNS servers" '[ $rc -eq 0 ] && [ "$(cat "$FAKE/dns")" = 192.168.1.32 ] && [ "$(cat "$FAKE/dnsmode")" = 1 ]'
check "router-dns sends only the pool and custom-DNS settings" '[ "$(cat "$FAKE/set-body")" = "Object=Device.DHCPv4.Server.Pool.1&Operation=Modify&DNSServers=192.168.1.32,Object=Device.Bridging.Bridge.1.X_AXON_DHCPv4ServerState&Operation=Modify&EnableCustomDNS=true&DNSServers=192.168.1.32" ]'
check "router-dns prints the undo to automatic" 'grep -q "undo: claude-vault router-dns auto" <<<"$out"'
rm -f "$FAKE/set-body"
out=$(bash "$VAULT" router-dns 192.168.1.32 2>&1); rc=$?
check "router-dns does nothing when already set" '[ $rc -eq 0 ] && grep -q "already" <<<"$out" && [ ! -f "$FAKE/set-body" ]'
out=$(bash "$VAULT" router-dns 192.168.1.32,192.168.1.1 2>&1); rc=$?
check "router-dns accepts two servers" '[ $rc -eq 0 ] && [ "$(cat "$FAKE/dns")" = 192.168.1.32,192.168.1.1 ] && grep -q "(undo: claude-vault router-dns 192.168.1.32)" <<<"$out"'
out=$(bash "$VAULT" router-dns auto 2>&1); rc=$?
check "router-dns auto turns custom DNS off" '[ $rc -eq 0 ] && [ "$(cat "$FAKE/dnsmode")" = 0 ] && [ "$(cat "$FAKE/set-body")" = "Object=Device.Bridging.Bridge.1.X_AXON_DHCPv4ServerState&Operation=Modify&EnableCustomDNS=false" ] && grep -q "undo: claude-vault router-dns 192.168.1.32,192.168.1.1" <<<"$out"'
rm -f "$FAKE/set-body"
out=$(bash "$VAULT" router-dns auto 2>&1); rc=$?
check "router-dns auto does nothing when already automatic" '[ $rc -eq 0 ] && grep -q "already automatic" <<<"$out" && [ ! -f "$FAKE/set-body" ]'
for bad in x 1.2.3 256.1.1.1 1.2.3.4,5.6.7.8,9.9.9.9 "1.2.3.4&Enable=0" "1.2.3.4${nl}x" "1.2.3.4," "auto,1.2.3.4"; do
  rm -f "$FAKE/set-body"
  out=$(bash "$VAULT" router-dns "$bad" 2>&1); rc=$?
  check "router-dns rejects bad input: ${bad//$nl/\\n}" '[ $rc -ne 0 ] && [ ! -f "$FAKE/set-body" ]'
done
touch "$FAKE/set-noop"; rm -f "$FAKE/router-log"
out=$(bash "$VAULT" router-dns 192.168.1.1 2>&1); rc=$?
check "router-dns notices when the change did not stick" '[ $rc -ne 0 ] && grep -q "custom DNS is not on" <<<"$out" && grep -q logout "$FAKE/router-log"'
rm -f "$FAKE/set-noop"; export ROUTER_PW="wrong"
out=$(bash "$VAULT" router-devices 2>&1); rc=$?
check "router login failure is reported" '[ $rc -ne 0 ] && grep -q "login failed" <<<"$out" && no_secret "$out"'
check "router temp files removed" '[ -z "$(ls "${TMPDIR:-/tmp}" | grep claude-vault-tmp)" ]'

# --- usage, setup needs a terminal ---
out=$(bash "$VAULT" 2>&1); rc=$?
check "no arguments shows usage" '[ $rc -ne 0 ] && grep -q "claude-vault setup" <<<"$out"'
out=$(bash "$VAULT" setup </dev/null 2>&1); rc=$?
check "setup refuses without a terminal" '[ $rc -ne 0 ] && grep -q "yourself" <<<"$out"'

echo "claude-vault tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
