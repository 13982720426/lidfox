#!/bin/bash
set -eu
cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# shellcheck source=src/lidfox
source src/lidfox

base="$tmp/base"
mkdir -p "$base"
heartbeat="$base/heartbeat"
config_file="$tmp/config.conf"
log="$tmp/lidfox.log"
battery_log="$tmp/lidfox-battery.log"

cat > "$config_file" <<'CFG'
LOW_BATTERY_THRESHOLD=20
DEEP_SAVE_THRESHOLD=40
DISPLAY_MODE=system
CFG

clock(){ echo 1000; }
readflag(){ echo 1; }
readlid(){ echo Yes; }
read_thermal(){ echo "0 nominal"; }
readpower(){ echo "Battery 35"; }
launchctl(){
  if [[ "$*" == *"org.lidfox.daemon"* ]]; then echo "pid = 111"; fi
  if [[ "$*" == *"org.lidfox.watchdog"* ]]; then echo "pid = 222"; fi
}
printf '%s pid=111 version=%s policy=battery_ok thermal=nominal config=ok interval=5 threshold=20 flag=1 display=off display_mode=system attempts=0 deep_enabled=1 deep_threshold=40 deep=active\n' 995 "$version" > "$heartbeat"
printf '%s 222\n' 996 > "$base/watchdog.heartbeat"

# 1. status --json
out_status=$(status --json)
plutil -convert xml1 -o /dev/null - <<< "$out_status"
[[ "$out_status" == *'"status":"RUNNING"'* ]]
[[ "$out_status" == *'"displayMode":"system"'* ]]
[[ "$out_status" == *'"deepSaveThreshold":40'* ]]

# 2. explain (text & json)
out_explain=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_LID="Yes" LIDFOX_TEST_POWER=$'Now drawing from '\''Battery Power'\''\n -InternalBattery-0 35%;' LIDFOX_TEST_THERMAL=0 LIDFOX_TEST_PAUSED=0 explain_cmd)
[[ "$out_explain" == *"Current decision: KEEP_AWAKE"* ]]
[[ "$out_explain" == *"Deep Save: active (threshold=40%)"* ]]

out_explain_json=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_LID="Yes" LIDFOX_TEST_POWER=$'Now drawing from '\''Battery Power'\''\n -InternalBattery-0 35%;' LIDFOX_TEST_THERMAL=0 LIDFOX_TEST_PAUSED=0 explain_cmd --json)
plutil -convert xml1 -o /dev/null - <<< "$out_explain_json"
[[ "$out_explain_json" == *'"decision":"KEEP_AWAKE"'* ]]
[[ "$out_explain_json" == *'"deepSaveActive":true'* ]]
[[ "$out_explain_json" == *'"displayKeepAwake":false'* ]]

# 3. explain low battery, paused, thermal
out_low=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_LID="Yes" LIDFOX_TEST_POWER=$'Now drawing from '\''Battery Power'\''\n -InternalBattery-0 15%;' LIDFOX_TEST_THERMAL=0 LIDFOX_TEST_PAUSED=0 explain_cmd --json)
[[ "$out_low" == *'"decision":"LOW_BATTERY_SLEEP"'* ]]

out_paused=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_LID="Yes" LIDFOX_TEST_POWER=$'Now drawing from '\''Battery Power'\''\n -InternalBattery-0 90%;' LIDFOX_TEST_THERMAL=0 LIDFOX_TEST_PAUSED=1 explain_cmd --json)
[[ "$out_paused" == *'"decision":"PAUSED"'* ]]

out_therm=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_LID="Yes" LIDFOX_TEST_POWER=$'Now drawing from '\''AC Power'\''\n -InternalBattery-0 90%;' LIDFOX_TEST_THERMAL=2 LIDFOX_TEST_PAUSED=0 explain_cmd --json)
[[ "$out_therm" == *'"decision":"THERMAL_THROTTLE"'* ]]

# 4. explain with ENABLE_ACTIVE_SLEEP=0 or lid=No -> ALLOW_SLEEP, not LOW_BATTERY_SLEEP
cat > "$config_file" <<'CFG2'
LOW_BATTERY_THRESHOLD=20
DEEP_SAVE_THRESHOLD=20
ENABLE_ACTIVE_SLEEP=0
DISPLAY_MODE=system
CFG2
out_nosleep=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_LID="No" LIDFOX_TEST_POWER=$'Now drawing from '\''Battery Power'\''\n -InternalBattery-0 15%;' LIDFOX_TEST_THERMAL=0 LIDFOX_TEST_PAUSED=0 explain_cmd --json)
[[ "$out_nosleep" == *'"decision":"ALLOW_SLEEP"'* ]]
[[ "$out_nosleep" == *'"activeSleepEnabled":false'* ]]

cat > "$config_file" <<'CFG3'
LOW_BATTERY_THRESHOLD=20
DEEP_SAVE_THRESHOLD=40
ENABLE_DEEP_SAVE=0
ENABLE_ACTIVE_SLEEP=1
CFG3
out_lidopen=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_LID="No" LIDFOX_TEST_POWER=$'Now drawing from '\''Battery Power'\''\n -InternalBattery-0 15%;' LIDFOX_TEST_THERMAL=0 LIDFOX_TEST_PAUSED=0 explain_cmd --json)
[[ "$out_lidopen" == *'"decision":"ALLOW_SLEEP"'* ]]
out_nodeep=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_LID="Yes" LIDFOX_TEST_POWER=$'Now drawing from '\''Battery Power'\''\n -InternalBattery-0 70%;' LIDFOX_TEST_THERMAL=0 LIDFOX_TEST_PAUSED=0 explain_cmd --json)
[[ "$out_nodeep" != *'Deep Save'* ]]
[[ "$out_nodeep" == *'"deepSaveEnabled":false'* ]]
[[ "$out_explain_json" == *'"deepSaveActual":true'* ]]

# Fixed-input matrix for deepSaveActual (35% Battery, Lid=Yes, ENABLE_DEEP_SAVE=1)
cat > "$config_file" <<'CFG_MATRIX'
LOW_BATTERY_THRESHOLD=20
DEEP_SAVE_THRESHOLD=40
DISPLAY_MODE=system
ENABLE_DEEP_SAVE=1
THERMAL_THRESHOLD=3
THERMAL_RESUME_THRESHOLD=1
CFG_MATRIX
p35=$'Now drawing from '\''Battery Power'\''\n -InternalBattery-0 35%;'

# Stale heartbeat -> deepSaveActual: false
printf '%s pid=111 version=%s policy=battery_ok thermal=nominal config=ok interval=5 threshold=20 flag=1 display=off display_mode=system attempts=0 deep_enabled=1 deep_threshold=40 deep=active\n' 100 "$version" > "$heartbeat"
out_stale=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_LID="Yes" LIDFOX_TEST_POWER="$p35" LIDFOX_TEST_THERMAL=0 LIDFOX_TEST_PAUSED=0 explain_cmd --json)
[[ "$out_stale" == *'"deepSaveActual":false'* ]]

# PID mismatch -> deepSaveActual: false
printf '%s pid=999 version=%s policy=battery_ok thermal=nominal config=ok interval=5 threshold=20 flag=1 display=off display_mode=system attempts=0 deep_enabled=1 deep_threshold=40 deep=active\n' 995 "$version" > "$heartbeat"
out_pid_mismatch=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_LID="Yes" LIDFOX_TEST_POWER="$p35" LIDFOX_TEST_THERMAL=0 LIDFOX_TEST_PAUSED=0 explain_cmd --json)
[[ "$out_pid_mismatch" == *'"deepSaveActual":false'* ]]

# Valid heartbeat with deep=restore_pending or deep=failed -> deepSaveActual: false
printf '%s pid=111 version=%s policy=battery_ok thermal=nominal config=ok interval=5 threshold=20 flag=1 display=off display_mode=system attempts=0 deep_enabled=1 deep_threshold=40 deep=restore_pending\n' 995 "$version" > "$heartbeat"
out_pending=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_LID="Yes" LIDFOX_TEST_POWER="$p35" LIDFOX_TEST_THERMAL=0 LIDFOX_TEST_PAUSED=0 explain_cmd --json)
[[ "$out_pending" == *'"deepSaveActual":false'* ]]

printf '%s pid=111 version=%s policy=battery_ok thermal=nominal config=ok interval=5 threshold=20 flag=1 display=off display_mode=system attempts=0 deep_enabled=1 deep_threshold=40 deep=failed\n' 995 "$version" > "$heartbeat"
out_failed=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_LID="Yes" LIDFOX_TEST_POWER="$p35" LIDFOX_TEST_THERMAL=0 LIDFOX_TEST_PAUSED=0 explain_cmd --json)
[[ "$out_failed" == *'"deepSaveActual":false'* ]]

# Thermal hysteresis: running daemon in thermal_protection at level 2 (between 3 and 1) -> explain keeps THERMAL_THROTTLE
printf '%s pid=111 version=%s policy=thermal_protection thermal=serious config=ok interval=5 threshold=20 flag=0 display=off display_mode=system attempts=0 deep_enabled=1 deep_threshold=40 deep=off\n' 995 "$version" > "$heartbeat"
out_therm_hyst=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_LID="Yes" LIDFOX_TEST_POWER="$p35" LIDFOX_TEST_THERMAL=2 LIDFOX_TEST_PAUSED=0 explain_cmd --json)
[[ "$out_therm_hyst" == *'"decision":"THERMAL_THROTTLE"'* ]]

# 5. doctor --json: healthy when both running; unhealthy when daemon/watchdog stopped; status --json preserves configured values when stopped
cat > "$config_file" <<'CFG_STOP'
LOW_BATTERY_THRESHOLD=25
DEEP_SAVE_THRESHOLD=40
DISPLAY_MODE=system
CFG_STOP
external_assertions(){ echo ""; }
# A live PID without its own heartbeat is not a stopped process. At 45s
# (30 + 3 * 5) the current process's heartbeat expires.
check_heartbeat_detail() {
  local result rc=0
  printf '%s pid=%s interval=5\n' "$1" "$2" > "$heartbeat"
  result=$(LIDFOX_TEST_CONFIG="$config_file" doctor_cmd --json) || rc=$?
  [[ $rc == 1 && "$result" == *"\"daemonStatus\":\"$3\""* ]]
}
check_heartbeat_detail 995 999 AWAITING_HEARTBEAT
check_heartbeat_detail 955 111 STALE
# Interval > 60 in heartbeat must not be accepted as RUNNING
printf '%s pid=111 interval=75\n' 995 > "$heartbeat"
rc_int75=0
out_int75=$(LIDFOX_TEST_CONFIG="$config_file" doctor_cmd --json) || rc_int75=$?
[[ $rc_int75 == 1 && "$out_int75" == *'"daemon":"fail"'* ]]
printf '%s pid=111 version=%s policy=battery_ok thermal=nominal config=ok interval=5 threshold=25 flag=1 display=off display_mode=system attempts=0 deep_enabled=1 deep_threshold=40 deep=active\n' 995 "$version" > "$heartbeat"
out_doc=$(LIDFOX_TEST_CONFIG="$config_file" doctor_cmd --json)
plutil -convert xml1 -o /dev/null - <<< "$out_doc"
[[ "$out_doc" == *'"healthy":true'* && "$out_doc" == *'"status":"healthy"'* ]]
[[ "$out_doc" == *'"daemon":"ok"'* ]]
[[ "$out_doc" == *'"watchdog":"ok"'* ]]
[[ "$out_doc" == *'"daemonStatus":"RUNNING"'* ]]

# Disk changes must not replace values from the live heartbeat before reload.
printf 'DISPLAY_MODE=lid-off\nLOW_BATTERY_THRESHOLD=30\nDEEP_SAVE_THRESHOLD=20\n' > "$tmp/new.conf"
out_reload=$(LIDFOX_TEST_CONFIG="$tmp/new.conf" status --json)
printf 'LOW_BATTERY_THRESHOLD=120\n' > "$tmp/bad.conf"
out_invalid=$(LIDFOX_TEST_CONFIG="$tmp/bad.conf" status --json)

launchctl(){ :; }
set +e
out_doc_fail=$(LIDFOX_TEST_CONFIG="$config_file" doctor_cmd --json)
doc_rc=$?
out_status_stopped=$(LIDFOX_TEST_CONFIG="$config_file" status --json)
st_rc=$?
set -e
[[ $doc_rc -eq 1 && $st_rc -eq 1 ]]
[[ "$out_doc_fail" == *'"daemonStatus":"STOPPED"'* ]]
[[ "$out_doc_fail" == *'"healthy":false'* && "$out_doc_fail" == *'"status":"unhealthy"'* ]]
[[ "$out_status_stopped" == *'"policy":"unknown"'* && "$out_status_stopped" == *'"deepSave":"unknown"'* ]]
[[ "$out_status_stopped" == *'"displayMode":"system"'* && "$out_status_stopped" == *'"lowBatteryThreshold":25'* && "$out_status_stopped" == *'"deepSaveThreshold":40'* ]]
[[ "$out_status_stopped" == *'"policy":"battery_ok"'* && "$out_status_stopped" == *'"deepSave":"active"'* && "$out_status_stopped" == *'"heartbeatAge":5'* ]]
out_stopped=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_LID="Yes" LIDFOX_TEST_POWER="$p35" LIDFOX_TEST_THERMAL=0 LIDFOX_TEST_PAUSED=0 explain_cmd --json)
[[ "$out_stopped" == *'"deepSaveActual":false'* ]]

# 5b. doctor --export produces sanitized diagnostic output
out_export=$(LIDFOX_TEST_CONFIG="$config_file" doctor_cmd --export)
[[ "$out_export" == *"=== LidFox Diagnostic Export ==="* ]]
[[ "$out_export" == *"--- status --json ---"* ]]

# 6. Structured JSON assertions for stopped status and configured vs effective thresholds
cat > "$config_file" <<'CFG_THRESH'
LOW_BATTERY_THRESHOLD=25
DEEP_SAVE_THRESHOLD=20
DISPLAY_MODE=system
CFG_THRESH
set +e
out_thresh=$(LIDFOX_TEST_CONFIG="$config_file" status --json)
thresh_rc=$?
set -e
[[ $thresh_rc -eq 1 ]]
if command -v python3 >/dev/null 2>&1; then
  PYTHONOPTIMIZE=0 python3 - "$out_doc" "$out_status_stopped" "$out_thresh" "$out_reload" "$out_invalid" <<'PY'
import json, sys

doc = json.loads(sys.argv[1])
assert doc["healthy"] is True and doc["status"] == "healthy"
assert doc["checks"]["daemon"] == "ok" and doc["checks"]["watchdog"] == "ok"

stopped = json.loads(sys.argv[2])
assert stopped["daemon"]["status"] == "STOPPED"
assert stopped["policy"] == "unknown"
assert stopped["deepSave"] == "unknown"
assert stopped["configHealth"] == "unknown"
assert stopped["configured"]["displayMode"] == "system"
assert stopped["configured"]["lowBatteryThreshold"] == 25
assert stopped["configured"]["deepSaveThreshold"] == 40
assert stopped["lastReport"]["policy"] == "battery_ok"
assert stopped["lastReport"]["deepSave"] == "active"
assert stopped["lastReport"]["heartbeatAge"] == 5

thresh = json.loads(sys.argv[3])
assert thresh["configured"]["lowBatteryThreshold"] == 25
assert thresh["configured"]["deepSaveThreshold"] == 20
assert thresh["effective"]["lowBatteryThreshold"] == 25
assert thresh["effective"]["deepSaveThreshold"] == 25
assert thresh["effective"]["source"] == "calculated"

reload, invalid = map(json.loads, sys.argv[4:6])
assert reload["configured"]["displayMode"] == "lid-off"
assert reload["configured"]["deepSaveThreshold"] == 20
assert invalid["configured"]["configHealth"] == "invalid"
for report in (reload, invalid):
    assert report["effective"] == dict(source="daemon", displayMode="system",
                                       deepSaveThreshold=40, lowBatteryThreshold=25)
PY
else
  echo "SKIP structured JSON assertions: python3 unavailable" >&2
fi

# CLI 和菜单栏使用同一份截止时间，状态查询无需管理员权限。
touch "$base/paused"
timer_start 24h >/dev/null
for bad in 0m 25h 1441m 1s -1h 08m invalid '1m;false'; do
  if timer_start "$bad" >/dev/null 2>&1; then exit 1; fi
done
timer_info=$(main timer status --json)
[[ "$timer_info" == '{"expiresAt":87400,"remainingSeconds":86400,"restore":"paused"}' ]]
launchctl(){
  if [[ "$*" == *"org.lidfox.daemon"* ]]; then echo "pid = 111"; fi
  if [[ "$*" == *"org.lidfox.watchdog"* ]]; then echo "pid = 222"; fi
}
for cmd in status explain; do
  result=$(main "$cmd" --json)
  [[ "$result" == *"$timer_info"* && "$result" == *'"paused":false'* ]]
done
timer_cancel
timer_cancel
[[ "$(main timer status --json)" == *'"remainingSeconds":0'* ]]

# Process trigger overrides paused in explain --json
cat > "$config_file" <<'CFG_TP'
LOW_BATTERY_THRESHOLD=20
DISPLAY_MODE=system
TRIGGER_PROCESSES=RustDesk,UU
CFG_TP
out_tp_hit=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_PAUSED=1 LIDFOX_TEST_PROCS=$'/Applications/RustDesk.app/Contents/MacOS/RustDesk' explain_cmd --json)
[[ "$out_tp_hit" == *'"triggerActive":true'* && "$out_tp_hit" == *'"triggerProcesses":"RustDesk"'* && "$out_tp_hit" == *'"paused":false'* ]]
out_tp_miss=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_PAUSED=1 LIDFOX_TEST_PROCS=$'/usr/sbin/syslogd' explain_cmd --json)
[[ "$out_tp_miss" == *'"triggerActive":false'* && "$out_tp_miss" == *'"paused":true'* ]]
rm -f "$base/paused"

# lidfox hold preserves exit codes
./src/lidfox hold -- /usr/bin/true
set +e
./src/lidfox hold -- /usr/bin/false
hold_false_rc=$?
set -e
[[ "$hold_false_rc" -eq 1 ]]

# Schedule mode in explain --json
cat > "$config_file" <<'CFG_SCHED'
LOW_BATTERY_THRESHOLD=20
DISPLAY_MODE=system
SCHEDULE_MODE=quiet-hours
SCHEDULE_START=23:00
SCHEDULE_END=07:00
CFG_SCHED
out_sched_hit=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_HHMM=01:30 explain_cmd --json)
[[ "$out_sched_hit" == *'"scheduleMode":"quiet-hours"'* && "$out_sched_hit" == *'"schedulePaused":true'* && "$out_sched_hit" == *'"paused":true'* ]]
out_sched_miss=$(LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_HHMM=12:00 explain_cmd --json)
[[ "$out_sched_miss" == *'"schedulePaused":false'* && "$out_sched_miss" == *'"paused":false'* ]]

# timer_cancel loads SCHEDULE_MODE and resets SleepDisabled when paused by schedule
timer_start 1h >/dev/null
touch "$base/timer.guard"
pmset_calls=''
setflag(){ pmset_calls+="$1 "; }
LIDFOX_TEST_CONFIG="$config_file" LIDFOX_TEST_HHMM=01:30 timer_cancel
[[ "$pmset_calls" == '0 ' ]]
rm -f "$base/timer.guard"

echo "PASS cli status/explain/doctor tests"
