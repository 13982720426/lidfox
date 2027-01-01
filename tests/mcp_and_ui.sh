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
echo '2026-12-29 12:20:00 top_cpu_ge20= | name=PrivateApp cpu=64% rss_kib=2048' > "$tmp/load.log"
out=$(LIDFOX_LOAD_LOG="$tmp/load.log" LIDFOX_LOG="$tmp/empty" LIDFOX_BIN="$PWD/src/lidfox" LIDFOX_TEST_CONFIG="$tmp/config.conf" LIDFOX_TEST_LID="Yes" LIDFOX_TEST_POWER=$'Now drawing from '\''Battery Power'\''\n -InternalBattery-0 35%;' LIDFOX_TEST_THERMAL=0 LIDFOX_TEST_PAUSED=0 LIDFOX_BATTERY_LOG="$tmp/battery.log" build/lidfox-mcp <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"initialize"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"lidfox_explain"}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"lidfox_battery_stats"}}
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"lidfox_report"}}
{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"lidfox_shutdown"}}
RPC
)

echo "$out" | sed -n '1p' | grep -q '"serverInfo":{"name":"lidfox-mcp","version":"1.6.0"}'
echo "$out" | sed -n '2p' | grep -q '"lidfox_report"'
echo "$out" | sed -n '3p' | grep -q 'KEEP_AWAKE'
echo "$out" | sed -n '4p' | grep -q '9.5%'
echo "$out" | sed -n '5p' | grep -q 'hasData.*true'
echo "$out" | sed -n '5p' | grep -q process_1
[[ "$out" != *PrivateApp* ]]
echo "$out" | sed -n '6p' | grep -q 'permission_denied'

# 3. MCP returns JSON-RPC error when underlying CLI fails
err_out=$(LIDFOX_BIN="/usr/bin/false" build/lidfox-mcp <<'RPC'
{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"lidfox_explain"}}
RPC
)
echo "$err_out" | grep -q '"error"'

# 4. Verify screen lock does not silently fall back to displaysleepnow
if grep -q 'displaysleepnow' src/LidFoxApp.swift; then
  echo "FAIL: unexpected displaysleepnow fallback in LidFoxApp.swift" >&2
  exit 1
fi

# 5. Verify production LidLockStateMachine & strict integer validation directly
cat > "$tmp/lock_test.swift" <<'SWIFT'
import Foundation

@main
struct LockMachineTests {
    static func check(_ cond: @autoclosure () -> Bool, _ msg: String) {
        if !cond() {
            fputs("FAIL: \(msg)\n", stderr)
            exit(1)
        }
    }

    static func main() {
        // 1. Open start -> immediate lid close locks once
        let m1 = LidLockStateMachine()
        m1.initialize(closed: false)
        var locks1 = 0
        m1.receiveIOKit(closed: true, lockEnabled: true) { locks1 += 1; return true }
        check(locks1 == 1 && m1.phase == .locked, "open start -> close locks once")

        // 2. Closed start -> does NOT lock on startup
        let m2 = LidLockStateMachine()
        m2.initialize(closed: true)
        var locks2 = 0
        let seq2 = m2.beginAsyncPoll()
        m2.receivePoll(.closed, pollSeq: seq2, lockEnabled: true) { locks2 += 1; return true }
        check(locks2 == 0 && m2.phase == .locked, "closed start does not lock")

        // 3. Stale async open poll after IOKit close -> discarded, remote unlock does NOT re-lock
        let m3 = LidLockStateMachine()
        m3.initialize(closed: false)
        let staleSeq = m3.beginAsyncPoll()
        var locks3 = 0
        m3.receiveIOKit(closed: true, lockEnabled: true) { locks3 += 1; return true }
        m3.receivePoll(.open, pollSeq: staleSeq, lockEnabled: true) { locks3 += 1; return true }
        let postSeq = m3.beginAsyncPoll()
        m3.receivePoll(.closed, pollSeq: postSeq, lockEnabled: true) { locks3 += 1; return true }
        check(locks3 == 1, "stale open poll discarded; no duplicate lock")

        // 4. Unknown reading does NOT reset lid cycle
        m3.receivePoll(.unknown, pollSeq: m3.beginAsyncPoll(), lockEnabled: true) { locks3 += 1; return true }
        m3.receivePoll(.closed, pollSeq: m3.beginAsyncPoll(), lockEnabled: true) { locks3 += 1; return true }
        check(locks3 == 1, "unknown reading preserves lid cycle")

        // 5. Quick open + re-close resets cycle and locks again
        m3.receiveIOKit(closed: false, lockEnabled: true) { locks3 += 1; return true }
        check(m3.phase == .idle, "open resets phase to idle")
        m3.receiveIOKit(closed: true, lockEnabled: true) { locks3 += 1; return true }
        check(locks3 == 2 && m3.phase == .locked, "re-close locks again")

        // 6. Lock failure enters failed state with bounded retry, then succeeds
        let m4 = LidLockStateMachine()
        m4.initialize(closed: false)
        var attempts = 0
        m4.receiveIOKit(closed: true, lockEnabled: true) { attempts += 1; return false }
        check(m4.phase == .failed(attempts: 1), "failure recorded")
        m4.receivePoll(.closed, pollSeq: m4.beginAsyncPoll(), lockEnabled: true) { attempts += 1; return true }
        check(attempts == 2 && m4.phase == .locked, "bounded retry succeeds")

        // 7. Production NumericInputValidator strict integer validation
        check(NumericInputValidator.parseInteger("2.5", in: 0...100) == nil, "reject decimal")
        check(NumericInputValidator.parseInteger("-1", in: 0...100) == nil, "reject negative")
        check(NumericInputValidator.parseInteger("1a5", in: 0...100) == nil, "reject non-digit")
        check(NumericInputValidator.parseInteger("200", in: 0...100) == nil, "reject out of range")
        check(NumericInputValidator.parseInteger("", in: 0...100) == nil, "reject empty")
        check(NumericInputValidator.parseInteger("0", in: 0...100) == 0, "accept lower bound")
        check(NumericInputValidator.parseInteger("99", in: 0...100) == 99, "accept normal int")
        check(NumericInputValidator.parseInteger("100", in: 0...100) == 100, "accept upper bound")

        print("PASS LidLockStateMachine 6 scenarios + NumericInputValidator")
    }
}
SWIFT
swiftc src/LidLockStateMachine.swift "$tmp/lock_test.swift" -o "$tmp/lock_test"
"$tmp/lock_test"

echo "PASS mcp stdio server and SwiftUI menu build"
