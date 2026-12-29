#!/bin/bash
set -eu
cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/battery.log" <<'LOG'
2026-12-29 12:33:34 reason=wake_gap source=Battery duration=31m40s start=77% end=72% delta=-5 discharge=9.5%/h
LOG

cat > "$tmp/config.conf" <<'CFG'
LOW_BATTERY_THRESHOLD=20
DEEP_SAVE_THRESHOLD=40
DISPLAY_MODE=system
CFG

# 1. Verify SwiftUI Menu Bar .app bundle built cleanly
[[ -x build/LidFox.app/Contents/MacOS/LidFox ]] || { echo "FAIL: build/LidFox.app missing" >&2; exit 1; }
plutil -lint build/LidFox.app/Contents/Info.plist >/dev/null

# 2. Test stdio MCP server (initialize, tools/list, lidfox_explain, lidfox_battery_stats, forbidden tool)
out=$(LIDFOX_BIN="$PWD/src/lidfox" LIDFOX_TEST_CONFIG="$tmp/config.conf" LIDFOX_TEST_LID="Yes" LIDFOX_TEST_POWER=$'Now drawing from '\''Battery Power'\''\n -InternalBattery-0 35%;' LIDFOX_TEST_THERMAL=0 LIDFOX_TEST_PAUSED=0 LIDFOX_BATTERY_LOG="$tmp/battery.log" build/lidfox-mcp <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"initialize"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"lidfox_explain"}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"lidfox_battery_stats"}}
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"lidfox_shutdown"}}
RPC
)

echo "$out" | sed -n '1p' | grep -q '"serverInfo":{"name":"lidfox-mcp","version":"1.4.0"}'
echo "$out" | sed -n '2p' | grep -q '"lidfox_explain"'
echo "$out" | sed -n '3p' | grep -q 'KEEP_AWAKE'
echo "$out" | sed -n '4p' | grep -q '9.5%'
echo "$out" | sed -n '5p' | grep -q 'permission_denied'

# 3. MCP returns JSON-RPC error when underlying CLI fails
err_out=$(LIDFOX_BIN="/usr/bin/false" build/lidfox-mcp <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"lidfox_explain"}}
RPC
)
echo "$err_out" | grep -q '"error"'

echo "PASS mcp stdio server and SwiftUI menu build"
