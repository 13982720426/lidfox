#!/bin/bash
set -eu
cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# shellcheck source=src/lidfox-watchdog
source src/lidfox-watchdog

base="$tmp/base"
mkdir -p "$base"
touch "$base/lidfox"
chmod +x "$base/lidfox"
heartbeat="$base/heartbeat"
deep_file="$base/deep.original"
log="$tmp/watchdog.log"

sim_now=1000
sim_flag=1
sim_alive=1
sim_profile="1 0"

clock() { echo "$sim_now"; }
readflag() { echo "$sim_flag"; }
setflag() { sim_flag="$1"; }
is_daemon_alive() { (( sim_alive == 1 )); }
battery_profile() { echo "$sim_profile"; }
write_profile() { sim_profile="$1 $2"; }

assert_eq() {
  local got="$1" want="$2" msg="$3"
  if [[ "$got" != "$want" ]]; then
    echo "FAIL: $msg (got='$got' want='$want')" >&2
    exit 1
  fi
}

# 1. Fresh heartbeat & alive -> no action
printf '%s pid=123 interval=5\n' 990 > "$heartbeat"
printf '0 1\n' > "$deep_file"
sim_now=1000 sim_flag=1 sim_alive=1 sim_profile="1 0"
check_once
assert_eq "$sim_flag" "1" "fresh heartbeat keeps flag"
assert_eq "$sim_profile" "1 0" "fresh heartbeat keeps profile"
[[ -f "$deep_file" ]] || { echo "FAIL: deep_file removed prematurely" >&2; exit 1; }

# 2. Stale heartbeat (45s) but daemon alive (< 75s hard limit) -> no action
sim_now=1035
check_once
assert_eq "$sim_flag" "1" "alive daemon below hard limit keeps flag"

# 3. Stale heartbeat (45s) and daemon dead -> restores flag & deep profile
sim_alive=0
check_once
assert_eq "$sim_flag" "0" "dead daemon restores SleepDisabled=0"
assert_eq "$sim_profile" "0 1" "dead daemon restores battery profile"
[[ ! -f "$deep_file" ]] || { echo "FAIL: deep_file should be removed after restore" >&2; exit 1; }

# 4. Post-sleep wake gap while daemon is alive -> grace period prevents premature restore
printf '%s pid=123 interval=5\n' 1000 > "$heartbeat"
printf '0 1\n' > "$deep_file"
last_check_ts=1005 wake_grace_until=0
sim_now=5000 sim_flag=0 sim_alive=1 sim_profile="1 0"
check_once
assert_eq "$sim_profile" "1 0" "post-wake grace period preserves deep profile"
[[ -f "$deep_file" ]] || { echo "FAIL: deep_file should be preserved during wake grace" >&2; exit 1; }

# 5. Hard timeout after wake grace expires (no wake gap) -> restores flag
sim_now=5040 sim_flag=1 sim_alive=1
check_once
assert_eq "$sim_flag" "0" "hard timeout after grace restores SleepDisabled=0"
rm -f "$deep_file"

# 6. Missing heartbeat & dead daemon -> restores flag
rm -f "$heartbeat"
sim_flag=1 sim_alive=0
check_once
assert_eq "$sim_flag" "0" "missing heartbeat + dead daemon restores SleepDisabled=0"

# 7. Paused state -> no action
touch "$base/paused"
sim_flag=1 sim_alive=0
check_once
assert_eq "$sim_flag" "1" "paused state does not intervene"
touch "$base/timer.guard"
check_once
assert_eq "$sim_flag" "0" "timer over pause must not suppress watchdog recovery"
rm -f "$base/timer.guard"
sim_flag=1
check_once
assert_eq "$sim_flag" "1" "paused watchdog restored after timer"
rm -f "$base/paused"

# 8. Uninstalled ($base/lidfox missing) -> no action
rm -f "$base/lidfox"
sim_flag=1 sim_alive=0
check_once
assert_eq "$sim_flag" "1" "uninstalled state does not intervene"

grep -q '\[WATCHDOG\]' "$log" || { echo "FAIL: expected WATCHDOG log entries" >&2; exit 1; }
# 存活但缺少有效心跳，恢复有效读数后重新计时。
touch "$base/lidfox"; chmod +x "$base/lidfox"
sim_alive=1 sim_now=6000 sim_flag=1
check_once
for sim_now in 6015 6030 6045 6060; do check_once; done
assert_eq "$sim_flag" 1 'missing below deadline'
sim_now=6075; check_once
assert_eq "$sim_flag" 0 'missing hard deadline'
sim_now=6090 sim_flag=1; echo '6090 pid=123 interval=5' > "$heartbeat"; check_once
echo 'garbage' > "$heartbeat"
for sim_now in 6105 6120 6135 6150 6165; do check_once; done
assert_eq "$sim_flag" 1 'fresh heartbeat cleared deadline'
sim_now=6180; check_once
assert_eq "$sim_flag" 0 'invalid hard deadline'
watch_pulse
assert_eq "$(cat "$base/watchdog.heartbeat")" "$sim_now $$" 'watchdog pulse'
echo "PASS watchdog recovery and heartbeat checks"
