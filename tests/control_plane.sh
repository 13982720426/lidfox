#!/bin/bash
set -eu
cd "$(dirname "$0")/.."

ctl="build/lidfox-ctl"
tmp=$(mktemp -d)
srv_pid=""
cleanup() {
  if [[ -n "$srv_pid" ]]; then
    kill "$srv_pid" 2>/dev/null || true
    wait "$srv_pid" 2>/dev/null || true
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT

# 1. Unsigned ordinary user: reads allowed, privileged writes denied
out_user=$(LIDFOX_ALLOW_TEST_IDENTITY=1 $ctl --handle --uid 501 <<'REQ'
{"apiVersion":1,"requestId":"r1","operation":"status.get"}
{"apiVersion":1,"requestId":"r2","operation":"config.get"}
{"apiVersion":1,"requestId":"r3","operation":"config.update","expectedRevision":1,"parameters":{"sleepThreshold":"25"}}
{"apiVersion":1,"requestId":"r4","operation":"session.start","expectedRevision":1,"parameters":{"durationSeconds":"3600"}}
{"apiVersion":1,"requestId":"r5","operation":"uninstall","expectedRevision":1}
{"apiVersion":1,"requestId":"r6","operation":"shutdown.now","expectedRevision":1}
{"apiVersion":1,"requestId":"r7","operation":"protection.disable","expectedRevision":1}
REQ
)
echo "$out_user" | sed -n '1p' | grep -q '"result":"ok"'
echo "$out_user" | sed -n '2p' | grep -q '"result":"ok"'
echo "$out_user" | sed -n '3p' | grep -q '"errorCode":"permission_denied"'
echo "$out_user" | sed -n '4p' | grep -q '"errorCode":"permission_denied"'
echo "$out_user" | sed -n '5p' | grep -q '"errorCode":"permission_denied"'
echo "$out_user" | sed -n '6p' | grep -q '"errorCode":"permission_denied"'
echo "$out_user" | sed -n '7p' | grep -q '"errorCode":"permission_denied"'

# 2. Root / signed preauth: revision bump, idempotent replay, mismatch, conflict, lease cap, missing expectedRevision
out_root=$(LIDFOX_ALLOW_TEST_IDENTITY=1 $ctl --handle --uid 0 <<'REQ'
{"apiVersion":1,"requestId":"w1","operation":"config.update","expectedRevision":1,"parameters":{"sleepThreshold":"25","displayMode":"system"}}
{"apiVersion":1,"requestId":"w1","operation":"config.update","expectedRevision":1,"parameters":{"sleepThreshold":"25","displayMode":"system"}}
{"apiVersion":1,"requestId":"w1","operation":"config.update","expectedRevision":1,"parameters":{"sleepThreshold":"30"}}
{"apiVersion":1,"requestId":"w2","operation":"config.update","expectedRevision":1,"parameters":{"sleepThreshold":"30"}}
{"apiVersion":1,"requestId":"w3","operation":"session.start","expectedRevision":2,"parameters":{"durationSeconds":"90000"}}
{"apiVersion":1,"requestId":"w4","operation":"session.start","expectedRevision":2,"parameters":{"durationSeconds":"3600"}}
{"apiVersion":1,"requestId":"w5","operation":"config.update","parameters":{"sleepThreshold":"35"}}
REQ
)
l1=$(echo "$out_root" | sed -n '1p')
l2=$(echo "$out_root" | sed -n '2p')
l3=$(echo "$out_root" | sed -n '3p')
l4=$(echo "$out_root" | sed -n '4p')
l5=$(echo "$out_root" | sed -n '5p')
l6=$(echo "$out_root" | sed -n '6p')
l7=$(echo "$out_root" | sed -n '7p')

[[ "$l1" == *'"revision":2'* && "$l1" == *'"result":"applied"'* ]]
[[ "$l1" == "$l2" ]]
[[ "$l3" == *'"errorCode":"invalid_argument"'* ]]
[[ "$l4" == *'"errorCode":"revision_conflict"'* ]]
[[ "$l5" == *'"errorCode":"invalid_argument"'* ]]
[[ "$l6" == *'"revision":3'* && "$l6" == *'"result":"applied"'* ]]
[[ "$l7" == *'"errorCode":"invalid_argument"'* ]]

# 3. Signed preauthorized non-root client + atomic config.update rejection
out_signed=$(LIDFOX_ALLOW_TEST_IDENTITY=1 $ctl --handle --uid 501 --signed --preauth config.update <<'REQ'
{"apiVersion":1,"requestId":"s1","operation":"config.update","expectedRevision":1,"parameters":{"deepSaveThreshold":"40"}}
{"apiVersion":1,"requestId":"s2","operation":"uninstall","expectedRevision":2}
{"apiVersion":1,"requestId":"s3","operation":"config.update","expectedRevision":2,"parameters":{"sleepThreshold":"32","deepSaveThreshold":"101"}}
{"apiVersion":1,"requestId":"s4","operation":"config.get"}
REQ
)
echo "$out_signed" | sed -n '1p' | grep -q '"result":"applied"'
echo "$out_signed" | sed -n '2p' | grep -q '"errorCode":"permission_denied"'
echo "$out_signed" | sed -n '3p' | grep -q '"errorCode":"invalid_argument"'
echo "$out_signed" | sed -n '4p' | grep -q '"sleepThreshold":"20"'

# 4. Live Unix socket server + kernel getpeereid verification
sock="$tmp/lidfox.sock"
"$ctl" --serve "$sock" > "$tmp/srv.out" 2>&1 &
srv_pid=$!
for _ in {1..20}; do
  [[ -S "$sock" ]] && grep -q '^READY$' "$tmp/srv.out" && break
  sleep 0.1
done
[[ -S "$sock" ]] || { echo "FAIL: socket not ready" >&2; exit 1; }

sock_r1=$(printf '{"apiVersion":1,"requestId":"sock1","operation":"status.get"}' | nc -U "$sock")
plutil -convert xml1 -o /dev/null - <<< "$sock_r1"
[[ "$sock_r1" == *'"result":"ok"'* ]]

if [[ $EUID -ne 0 ]]; then
  sock_r2=$(printf '{"apiVersion":1,"requestId":"sock2","operation":"config.update","expectedRevision":1,"parameters":{"sleepThreshold":"30"}}' | nc -U "$sock")
  [[ "$sock_r2" == *'"errorCode":"permission_denied"'* ]]
fi

echo "PASS control plane auth, idempotency, revision, and socket tests"
