#!/usr/bin/env bash
# Proves the KuKu relay with the real image, and that a RustDesk from before it left the catalog keeps working.
# CI only: it deploys apps.
#   sudo env CI=true PATFIXIT_HOME=/opt/patfixit-ci bash tests/kuku_relay.sh
set -uo pipefail

[[ "${CI:-}" == true && "${PATFIXIT_HOME:-}" == /opt/patfixit-ci ]] || { echo "This test is for CI only" >&2; exit 2; }
cd "$(dirname "$0")/.." || exit 1
H=$PATFIXIT_HOME; U=http://127.0.0.1:17690; bad=0
check() { local what=$1; shift; if "$@"; then echo "ok   $what"; else echo "FAIL $what"; bad=$((bad + 1)); fi; }
code() { curl -s -o /dev/null -m 10 -w '%{http_code}' "$@"; }
is()   { [[ "$1" == "$2" ]] || { echo "     got '$1', expected '$2'"; return 1; }; }
stun() {  # a STUN binding request, the way a client asks for its own address
    python3 - <<'PY'
import os, socket, struct, sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(3); tid = os.urandom(12)
for _ in range(5):
    s.sendto(struct.pack("!HHI", 1, 0, 0x2112A442) + tid, ("127.0.0.1", 17690))
    try: data = s.recv(1500)
    except socket.timeout: continue
    sys.exit(0 if data[:2] == b"\x01\x01" and data[8:20] == tid else 1)
sys.exit(1)
PY
}

echo "== KuKu relay"
check "deploy" ./patfixit.sh deploy kuku-relay
key=$(grep -m1 '^KUKU_RELAY_KEY=' "$H/secrets/credentials.env" | cut -d= -f2-)
health=$(curl -s -m 10 "$U/healthz"); echo "     $health"
check "private mode, self-updates off" jq -e '.ok == true and .mode == "self_hosted" and .auto_update_enabled == false' <<< "$health"
check "the generated key is accepted" is "$(code -H "Authorization: Bearer $key" "$U/v1/self-hosted/peers")" 200
check "a wrong key is refused" is "$(code -H "Authorization: Bearer wrong-key-123" "$U/v1/self-hosted/peers")" 401
check "no key is refused" is "$(code "$U/v1/self-hosted/peers")" 401
check "the example key from its own docs is refused" is "$(code -H "Authorization: Bearer kuku_replace_with_your_key" "$U/v1/self-hosted/peers")" 401
check "UDP answers" stun
check "doesn't run as root" test "$(docker exec patfixit_kuku-relay id -u)" != 0
check "becomes healthy" bash -c 'for _ in $(seq 30); do [[ "$(docker inspect -f "{{.State.Health.Status}}" patfixit_kuku-relay)" == healthy ]] && exit 0; sleep 2; done; exit 1'
check "same key after a redeploy" bash -c './patfixit.sh deploy kuku-relay > /dev/null 2>&1; [[ "$(curl -s -o /dev/null -m 10 -w "%{http_code}" -H "Authorization: Bearer $1" http://127.0.0.1:17690/v1/self-hosted/peers)" == 200 ]]' _ "$key"

echo "== A RustDesk deployed by 20.0.0"
d=$H/data/rustdesk; mkdir -p "$d/data"
cat > "$d/docker-compose.yml" <<YML
services:
  rustdesk:
    image: rustdesk/rustdesk-server:latest
    container_name: patfixit_rustdesk
    restart: unless-stopped
    networks: [patfixit_net]
    command: hbbs
    ports: ["0.0.0.0:21116:21116", "0.0.0.0:21115:21115", "0.0.0.0:21116:21116/udp", "0.0.0.0:21118:21118"]
    volumes: ["$d/data:/root"]
networks:
  patfixit_net: {external: true}
YML
echo "rustdesk 21116" >> "$H/config/apps.map"; echo "rustdesk:21116" >> "$H/config/ports.map"
(cd "$d" && docker compose up -d) || check "start RustDesk" false
for _ in $(seq 15); do [[ -s "$d/data/id_ed25519.pub" ]] && break; sleep 2; done
id=$(cat "$d/data/id_ed25519.pub"); check "it has made its key" test -n "$id"
for c in "deploy rustdesk" "update rustdesk" backup status health; do
    # shellcheck disable=SC2086  # command and app name are separate words
    check "$c" ./patfixit.sh $c
done
check "still running, with the same key" test "$(docker inspect -f '{{.State.Running}}' patfixit_rustdesk) $(cat "$d/data/id_ed25519.pub")" == "true $id"
check "release verify" tools/release.sh verify
check "remove" ./patfixit.sh remove rustdesk
check "its data is still there" test "$(cat "$d/data/id_ed25519.pub")" == "$id"
check "and it can come back" ./patfixit.sh deploy rustdesk
check "with the same key" test "$(docker inspect -f '{{.State.Running}}' patfixit_rustdesk) $(cat "$d/data/id_ed25519.pub")" == "true $id"

echo; echo "$bad failed"; (( bad == 0 ))
