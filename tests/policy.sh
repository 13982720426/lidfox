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
stop_display(){ display_pid=""; }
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
reset; step 100; now=110; p=23; active_sleep; check "$pending" 0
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
if status > "$tmp/out"; then exit 1; fi
echo "$t $$" > "$base/watchdog.heartbeat"
status > "$tmp/out"; grep -q Daemon=RUNNING "$tmp/out"
t=250; if status > "$tmp/out"; then exit 1; fi; grep -q STALE "$tmp/out"
launchctl(){ :; }
if status > "$tmp/out"; then exit 1; fi; grep -q STOPPED "$tmp/out"

# Two-threshold mode: deep-save at 75% (stays online), active sleep at 70%
reset; printf 'DEEP_SAVE_THRESHOLD=75\nLOW_BATTERY_THRESHOLD=70\n' > "$config_file"
p=80; step 100; check "$flag/$deep/$profile" '1/off/0 1'
p=74; step 105; check "$flag/$deep/$profile/$pending" '1/active/1 0/0'
p=70; step 110; check "$flag/$deep/$pending" '0/active/1'
l=No; p=74; step 115; check "$flag/$deep/$profile" '1/off/0 1'

# Watchdog 恢复了原值并删除快照，进程恢复后应重新接管。
reset; printf 'DEEP_SAVE_THRESHOLD=75\nLOW_BATTERY_THRESHOLD=70\n' > "$config_file"
p=74; step 100; profile='0 1'; rm -f "$base/deep.original"
step 130; check "$deep/$profile" 'active/1 0'
check "$(cat "$base/deep.original")" '0 1'
# 外部改写不应覆盖最初的快照。
profile='1 1'; step 160; check "$profile" '1 0'
s=AC; step 165; check "$profile" '0 1'
# 失败后按间隔重试，连续失败四次后暂停，退出节能区间后重置。
reset; writes=0
write_profile(){ writes=$((writes+1)); return 1; }
step 100; step 105; check "$writes" 1
step 130; step 160; step 190; step 220; check "$writes/$deep" '4/failed'
l=No; step 225; l=Yes; step 230; check "$writes" 5
write_profile(){ profile="$1 $2"; }
step 260; check "$deep/$profile" 'active/1 0'
reset; printf 'DEEP_SAVE_THRESHOLD=10\nLOW_BATTERY_THRESHOLD=20\n' > "$config_file"
step 100; check "$deep/$pending" 'active/1'
grep -q 'deep_threshold=20 ' "$heartbeat"
reset; p=90; heartbeat="$tmp/missing/heartbeat"
step 100 2>/dev/null; check "$heartbeat_failed/$flag" '1/0'
step 105 2>/dev/null; check "$heartbeat_failed/$flag" '1/0'
heartbeat=$tmp/heartbeat; step 110; check "$heartbeat_failed/$flag" '0/1'

# Display policy decoupling tests
reset; p=90
echo 'DISPLAY_MODE=always-on' > "$config_file"; step 100
check "$flag/$DISPLAY_MODE" '1/always-on'
should_keep_display_awake || { echo "FAIL: always-on should keep display awake" >&2; exit 1; }

echo 'DISPLAY_MODE=system' > "$config_file"; step 105
check "$flag/$DISPLAY_MODE" '1/system'
if should_keep_display_awake; then echo "FAIL: system mode must not keep display awake" >&2; exit 1; fi
grep -q 'display_mode=system ' "$heartbeat"

echo 'DISPLAY_MODE=lid-off' > "$config_file"; l=Yes; step 110
check "$flag/$DISPLAY_MODE" '1/lid-off'
if should_keep_display_awake; then echo "FAIL: lid-off with lid closed must release display" >&2; exit 1; fi
l=No; step 115
check "$flag/$DISPLAY_MODE" '1/lid-off'
should_keep_display_awake || { echo "FAIL: lid-off with lid open should keep display awake" >&2; exit 1; }

if parse_config 'DISPLAY_MODE=bogus' >/dev/null 2>&1; then
  echo "FAIL: invalid DISPLAY_MODE should fail" >&2; exit 1
fi
check "$(LIDFOX_TEST_CONFIG="$config_file" ./src/lidfox display mode)" 'lid-off'

# Battery hysteresis (one-way: enter at threshold, exit strictly above threshold + BATTERY_HYSTERESIS)
reset
printf 'DEEP_SAVE_THRESHOLD=40\nLOW_BATTERY_THRESHOLD=20\nBATTERY_HYSTERESIS=2\n' > "$config_file"
l=Yes; s=Battery
p=41; step 100; check "$deep/$flag" 'off/1'
p=40; step 105; check "$deep/$flag" 'active/1'
p=41; step 110; check "$deep/$flag" 'active/1'
p=42; step 115; check "$deep/$flag" 'active/1'
p=43; step 120; check "$deep/$flag" 'off/1'

p=21; step 125; check "$flag/$reason" '1/battery_ok'
p=20; step 130; check "$flag/$reason" '0/low_battery'
p=21; step 135; check "$flag/$reason" '0/low_battery'
p=22; step 140; check "$flag/$reason" '0/low_battery'
p=23; step 145; check "$flag/$reason" '1/battery_ok'

# AC clears latched hysteresis immediately
p=20; step 150; check "$flag" 0
s=AC; p=21; step 155; check "$flag/$reason" '1/ac_power'
s=Battery; p=21; step 160; check "$flag/$reason" '1/battery_ok'

# Travel mode stays active when enabled with lid open, keeps releasing after lid close, and auto-resumes on lid open
reset; s=Battery; p=80; l=No
step 100; check "$flag" 1
touch "$base/travel"
step 105; check "$flag/$reason" '0/travel'
[[ -f "$base/travel" ]] || { echo "FAIL: travel marker cleared while lid still open" >&2; exit 1; }
l=Yes; step 110; check "$flag/$reason" '0/travel'
[[ -f "$base/travel" ]] || { echo "FAIL: travel marker removed while lid closed" >&2; exit 1; }
l=No; step 115; check "$flag/$reason" '1/battery_ok'
[[ ! -f "$base/travel" ]] || { echo "FAIL: travel marker not cleared on lid open" >&2; exit 1; }

echo "PASS $count checks + invalid config, segment and rotation tests"
