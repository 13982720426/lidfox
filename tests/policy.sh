#!/bin/bash
# 使用模拟设备与时钟，禁止以 root 身份测试。
set -e
[[ $EUID != 0 ]] || exit 2
cd "$(dirname "$0")/.."
source ./src/lidfox
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
base=$tmp
config_file=$base/config.conf
log=$base/test.log
battery_log=$base/power.log
heartbeat=$base/heartbeat
pmset(){ echo '禁止使用真实 pmset' >&2; exit 96; }
clock(){ echo "$t"; }
wake_stamp(){ echo "$wake_id"; }
readpower(){ echo "$s $p"; }
readlid(){ echo "$l"; }
read_thermal(){ echo "$h mock"; }
manage_display(){ display_pid=$want; }
readflag(){ echo "$flag"; }
setflag(){ if ((broken)); then return 1; fi; flag=$1; }
request_sleep(){ echo "$now" >> "$base/calls"; return "$rc"; }
profile='0 1'
battery_profile(){ echo "$profile"; }
write_profile(){ profile="$1 $2"; }
count=0
check(){
  if [[ "$1" != "$2" ]]; then echo "FAIL line ${BASH_LINENO[0]}: $1 != $2"; exit 1; fi
  count=$((count+1))
}
reset(){
  restore_profile
  init_state
  cp config/config.conf "$config_file"
  s=Battery p=20 l=Yes h=0 flag=1 wake_id=first t=100 rc=0 broken=0
  : > "$base/calls"
}
step(){
  t=$1
  tick || { echo "tick failed"; exit 1; }
  calls=$(awk 'END{print NR+0}' "$base/calls")
}
reset
check "$(parse_power "Now drawing from 'Battery Power'
 -InternalBattery-0 (id=12345)  20%; discharging;")" 'Battery 20'
for line in 'AC 15 0 0 1 ac_power' 'Battery 21 0 0 1 battery_ok' 'Battery 20 0 0 0 low_battery' 'Battery 19 0 0 0 low_battery' 'AC 50 1 0 0 thermal_protection' 'Battery 80 0 1 0 paused' 'Unknown 9 0 0 0 unknown_power' 'Battery -1 0 0 0 unknown_battery' 'Battery 101 0 0 0 unknown_battery'; do
 set -- $line; check "$(evaluate_policy "$1" "$2" "$3" "$4")" "$5 $6"
done
for rc in 0 1; do
 step 100; check "$flag/$display_pid" 0/0
 step 105; check "$calls" 0
 step 110; check "$calls" 1
 for ((i=115;i<=200;i+=5)); do step "$i"; done
 check "$(paste -sd, "$base/calls")" '110,140,200'
 reset
done
for p in -1 101 21; do step 100; step 110; check "$calls" 0; reset; done
h=2; step 100; step 110; check "$calls/$thermal_throttled" 1/1
wake_id=second; step 115; step 129; step 140; check "$calls" 1; step 145; check "$calls" 2
step 210; check "$calls" 2; check "$due" 240
s=AC; h=1; step 215; check "$flag/$display_pid/$attempts" 1/1/0
flag=0; step 220; check "$flag" 1
h=-1; step 225; step 230; check "$flag" 1; step 235; check "$flag" 0
h=0; step 240; check "$flag" 1
reset; h=-1; p=90; step 100; check "$flag" 0
reset; broken=1; step 100; step 110; check "$calls" 0
reset; step 100; l=No; step 110; check "$calls/$pending" 0/0
reset; step 100; touch "$base/paused"; step 110; check "$calls/$reason" 0/paused
unlink "$base/paused"
reset; step 100; s=AC; step 105; step 110; check "$calls/$flag" 0/1
reset; step 100; now=110; s=AC; active_sleep; check "$pending" 0
reset; step 100; now=110; l=No; active_sleep; check "$pending" 0
reset; step 100; now=110; touch "$base/paused"; active_sleep; check "$pending" 0; unlink "$base/paused"
reset; echo 'LOW_BATTERY_THRESHOLD=30' > "$config_file"; step 100; check "$LOW_BATTERY_THRESHOLD" 30
echo 'THERMAL_THRESHOLD=1' > "$config_file"; step 105; check "$config_health/$LOW_BATTERY_THRESHOLD" invalid/30
echo 'ENABLE_ACTIVE_SLEEP=0' > "$config_file"; step 110; check "$LOW_BATTERY_THRESHOLD/$calls" 20/0
for bad in 'LOW_BATTERY_THRESHOLD=101' 'oops' 'CHECK_INTERVAL=0' 'THERMAL_RESUME_THRESHOLD=3'; do
 if parse_config "$bad" >/dev/null; then exit 1; fi
done
reset; p=80; step 100
for ((i=105;i<=160;i+=5)); do step "$i"; done
p=79; s=AC; step 165; l=No; step 170
grep -q 'reason=source_change source=Battery.*discharge=55.4%/h' "$battery_log"
grep -q 'source=AC.*discharge=NA' "$battery_log"
LOG_MAX_BYTES=1 LOG_KEEP_FILES=2
for i in 1 2 3 4; do record INFO "$i"; done
[[ -f "$log.2" && ! -f "$log.3" ]]
reset; step 100; now=110; p=21; active_sleep; check "$pending" 0
reset; step 100; now=110; p=-1; active_sleep; check "$pending" 0
reset; step 100; now=110; echo 'ENABLE_ACTIVE_SLEEP=0' > "$config_file"; active_sleep; check "$pending" 0
reset; step 100; step 110; step 115; s=AC; step 120; check "$due/$attempts/$flag" 0/0/1
reset; h=2; s=AC; step 100; h=-1; step 105; check "$flag" 0; h=1; step 110; check "$flag" 1
reset; step 100; step 110; stamp_before=$wake_id; wake_id=again; step 115; step 120; l=No; step 125; check "$pending/$attempts" 0/0
reset; p=95; step 100; check "$flag" 1
reset; step 100; check "$profile/$deep" '1 0/active'
step 105; l=No; step 110; check "$profile/$deep" '0 1/off'
reset; profile='1 1'; step 100; s=AC; step 105; check "$profile" '1 1'
reset; profile='0 0'; step 100; init_state; l=No; step 105; check "$profile" '0 0'
reset; profile='0 1'; echo ENABLE_DEEP_SAVE=0 > "$config_file"; step 100; check "$profile" '0 1'
reset; step 100; touch "$base/paused"; step 105; check "$profile" '0 1'; unlink "$base/paused"
reset; step 100; write_profile(){ return 1; }; l=No; step 105; check "$deep" restore_pending
write_profile(){ profile="$1 $2"; }; step 110; check "$profile/$deep" '0 1/off'
reset; p=95; step 100
launchctl(){ echo "pid = $$"; }
pmset(){ echo simulated; }
status > "$tmp/out"; grep -q Daemon=RUNNING "$tmp/out"
t=250; if status > "$tmp/out"; then exit 1; fi; grep -q STALE "$tmp/out"
launchctl(){ :; }
if status > "$tmp/out"; then exit 1; fi; grep -q STOPPED "$tmp/out"
echo "PASS $count checks + invalid config, segment and rotation tests"
