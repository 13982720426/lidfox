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

# 倒计时只覆盖暂停，热保护、低电量和临近休眠的二次检查仍生效。
reset; p=80
touch "$base/paused"
step 100; check "$flag/$reason" '0/paused'
timer_start 1m >/dev/null
step 105; check "$flag/$timer_left/$timer_restore" '1/55/paused'
[[ -f "$base/timer.guard" ]] || exit 1
h=2; step 110; check "$flag/$reason" '0/thermal_protection'
h=0; step 115; check "$flag/$timer_left" '1/45'
p=20; step 120; check "$flag/$reason" '0/low_battery'
step 125; step 130; check "$calls" 1
p=80; step 135; check "$flag" 1
init_state; step 159; check "$flag/$timer_left" '1/1'
step 160; check "$flag/$reason/$timer_left" '0/paused/0'
[[ ! -f "$base/timer.guard" ]] || exit 1
timer_start 2h >/dev/null
step 165; check "$timer_left" 7195
timer_start 1m >/dev/null
step 170; check "$timer_left" 55
timer_cancel
step 175; check "$flag/$reason" '0/paused'
echo invalid > "$base/timer"
step 180; check "$flag/$timer_left" '0/0'
touch "$base/travel"
if timer_start 1m >/dev/null 2>&1; then exit 1; fi
rm -f "$base/travel" "$base/paused"
timer_start 1m >/dev/null
step 185; check "$timer_restore/$flag" 'normal/1'
step 245; check "$timer_left/$flag/$reason" '0/1/battery_ok'
timer_cancel

# 阶段边界使用同一读数，采样缺口不能计入清醒放电。
reset
battery_log=$tmp/phases
load_log=$tmp/load
src=Battery lid=Yes want=1 reason=battery_ok woke=0 now=100 pct=40
track_segment
load_rows(){
  printf '%s\n' '1 19.9 1 hidden' '2 20 2 /bin/At Limit' '3 200 3 hot' '4 90 4 b' '5 60 5 c' '6 50 6 d' '7 30 7 e'
}
maybe_sample_load
now=159; maybe_sample_load
check "$(awk 'END{print NR}' "$load_log")" 1
grep -q 'pid=3 name=hot.*pid=7 name=e' "$load_log"
check "$(grep -o 'pid=' "$load_log" | wc -l | tr -d ' ')" 5
load_rows(){ echo '2 20 2 /bin/At Limit'; }
now=160 pct=35 deep=active; track_segment; maybe_sample_load
grep -q 'phase=deep_save.*name=At_Limit' "$load_log"
grep -q 'delta=-5 .*phase=normal start_ts=100 end_ts=160' "$battery_log"
now=220 pct=20 want=0 reason=low_battery; track_segment; maybe_sample_load
grep -q 'delta=-15 .*phase=deep_save' "$battery_log"
now=230; track_segment
now=900 pct=19 woke=1 lid=No; track_segment; maybe_sample_load
grep -q 'delta=-1 discharge=NA phase=sleep_or_gap start_ts=230 end_ts=900' "$battery_log"
check "$(awk 'END{print NR}' "$load_log")" 2
running=1
printf '%s\n' '#!/bin/bash' 'echo "1798682919 No 0 nominal"' > "$base/thermal-check"
chmod 700 "$base/thermal-check"
sample_environment
check "$now/$lid/$therm_name" "1798682919/No/nominal"
echo 'echo invalid' > "$base/thermal-check"
sample_environment
check "$now/$lid/$therm_name" "$t/$l/mock"

# TRIGGER_PROCESSES validation & temporary override while paused
if parse_config 'TRIGGER_PROCESSES=UU;rm -rf /' >/dev/null 2>&1; then
  echo "FAIL: invalid TRIGGER_PROCESSES with semicolon should fail" >&2; exit 1
fi
reset; p=85; touch "$base/paused"
printf 'TRIGGER_PROCESSES=RustDesk, UU\n' > "$config_file"
LIDFOX_TEST_PROCS=$'/usr/sbin/syslogd\n/Applications/RustDesk.app/Contents/MacOS/RustDesk'
step 100
check "$flag/$paused" '1/0'
[[ "$trigger_matched" == *'RustDesk'* ]] || { echo "FAIL: expected RustDesk match" >&2; exit 1; }
LIDFOX_TEST_PROCS=$'/usr/sbin/syslogd'
step 105
check "$flag/$paused" '0/1'
unset LIDFOX_TEST_PROCS
printf 'TRIGGER_PROCESSES=\n' > "$config_file"

# hold.<pid> overrides paused while alive and cleans up when dead
printf '%s\n' "$$" > "$base/hold.$$"
step 110
check "$flag/$paused" '1/0'
rm -f "$base/hold.$$"
printf '99999999\n' > "$base/hold.99999999"
step 115
check "$flag/$paused" '0/1'
[[ ! -f "$base/hold.99999999" ]] || { echo "FAIL: stale hold file should be pruned" >&2; exit 1; }
rm -f "$base/paused"

# Time-of-day schedule (quiet-hours cross-midnight & work-hours)
if parse_config $'SCHEDULE_MODE=quiet-hours\nSCHEDULE_START=25:00\nSCHEDULE_END=07:00' >/dev/null 2>&1; then
  echo "FAIL: invalid SCHEDULE_START should fail" >&2; exit 1
fi
reset; p=85
printf 'SCHEDULE_MODE=quiet-hours\nSCHEDULE_START=23:00\nSCHEDULE_END=07:00\n' > "$config_file"
LIDFOX_TEST_HHMM=23:30 step 120
check "$flag/$paused" '0/1'
LIDFOX_TEST_HHMM=08:00 step 125
check "$flag/$paused" '1/0'
printf 'SCHEDULE_MODE=work-hours\nSCHEDULE_START=09:00\nSCHEDULE_END=22:00\n' > "$config_file"
LIDFOX_TEST_HHMM=14:00 step 130
check "$flag/$paused" '1/0'
LIDFOX_TEST_HHMM=22:30 step 135
check "$flag/$paused" '0/1'
unset LIDFOX_TEST_HHMM

# WAKE_ON_AC_PLUG validation and wake-on-ac.enabled flag management
if parse_config 'WAKE_ON_AC_PLUG=2' >/dev/null 2>&1; then
  echo "FAIL: invalid WAKE_ON_AC_PLUG=2 should fail" >&2; exit 1
fi
reset; p=85
printf 'WAKE_ON_AC_PLUG=1\n' > "$config_file"
step 140
[[ -f "$base/wake-on-ac.enabled" ]] || { echo "FAIL: wake-on-ac.enabled should exist when active" >&2; exit 1; }
touch "$base/paused"
step 145
[[ ! -f "$base/wake-on-ac.enabled" ]] || { echo "FAIL: wake-on-ac.enabled must be removed when paused" >&2; exit 1; }
rm -f "$base/paused"
printf 'WAKE_ON_AC_PLUG=0\n' > "$config_file"
step 150
[[ ! -f "$base/wake-on-ac.enabled" ]] || { echo "FAIL: wake-on-ac.enabled must be removed when disabled" >&2; exit 1; }

echo "PASS $count checks + invalid config, segment and rotation tests"
