#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
LOG='2026-01-01 23:59:00 +0000 Sleep Entering Sleep state (Charge:80%)
2026-01-02 00:00:00 +0000 DarkWake DarkWake from Deep Idle (Charge:80%)
2026-01-02 00:00:05 +0000 Sleep Entering Sleep state (Charge:80%)
2026-01-02 00:01:00 +0000 DarkWake DarkWake from Deep Idle (Charge:79%)
2026-01-02 00:01:03 +0000 Wake DarkWake to FullWake from Deep Idle (Charge:78%)'

report_en=$(printf '%s\n' "$LOG" | awk -f tools/sleep-report.awk)
[[ "$report_en" == *"Actual sleep 115s, dark wakes 2, paired background activity 8s"* ]]
[[ "$report_en" == *"80% -> 78%, delta -2%"* ]]

report_zh=$(printf '%s\n' "$LOG" | awk -v lang=zh -f tools/sleep-report.awk)
[[ "$report_zh" == *"115 秒，后台唤醒 2 次，已配对后台活动 8 秒"* ]]
[[ "$report_zh" == *"80% -> 78%"* ]]

# Closed-lid report (lidfox report --last / --days / --json / --redact)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

eval "$(/usr/bin/python3 - <<'PY'
from datetime import datetime
def ep(s): return int(datetime.strptime(s, "%Y-%m-%d %H:%M:%S").timestamp())
print(f"ts0a={ep('2026-12-29 23:00:00')} ts0b={ep('2026-12-30 00:00:00')}")
print(f"ts1a={ep('2026-12-30 23:30:00')} ts1b={ep('2026-12-31 01:30:00')}")
print(f"ts2b={ep('2026-12-31 02:30:00')} ts3b={ep('2026-12-31 03:00:00')}")
print(f"tsl1={ep('2026-12-30 23:45:00')} tsl2={ep('2026-12-30 23:46:00')}")
print(f"tsnow={ep('2026-12-31 03:13:20')}")
PY
)"

cat > "$tmp/battery.log" <<BATT
2026-12-29 23:00:00 reason=lid_open_or_unknown source=Battery duration=1h00m00s start=90% end=84% delta=-6 discharge=6.0%/h phase=normal start_ts=$ts0a end_ts=$ts0b
2026-12-30 23:30:00 reason=phase_change source=Battery duration=2h00m00s start=95% end=79% delta=-16 discharge=8.0%/h phase=normal start_ts=$ts1a end_ts=$ts1b
2026-12-31 01:30:00 reason=wake_gap source=Battery duration=1h00m00s start=79% end=73% delta=-6 discharge=6.0%/h phase=deep_save start_ts=$ts1b end_ts=$ts2b
2026-12-31 02:30:00 reason=wake_gap source=Battery duration=30m00s start=73% end=73% delta=0 discharge=NA phase=sleep_or_gap start_ts=$ts2b end_ts=$ts3b end_source=AC
BATT

cat > "$tmp/load.log" <<LOAD
2026-12-30 23:45:00 ts=$tsl1 phase=normal src=Battery pct=92% top_cpu_ge20= | pid=101 name=node cpu=88.5% rss_kib=204800 | pid=102 name=Chrome cpu=34.0% rss_kib=102400
2026-12-30 23:46:00 ts=$tsl2 phase=normal src=Battery pct=92% top_cpu_ge20= | pid=101 name=node cpu=62.0% rss_kib=204800
LOAD

cat > "$tmp/lidfox.log" <<'DAEMON'
2026-12-30 23:31:00 [CORRECTION] Battery(battery_ok) change 0 -> 1 verified=1
2026-12-31 02:00:00 [PROTECT] sleep request 1 pct=73% retry=30s if still awake
2026-12-31 02:30:00 [POWER] wake or sampling gap: 1800s
DAEMON

rep_json=$(LIDFOX_BATTERY_LOG="$tmp/battery.log" LIDFOX_LOAD_LOG="$tmp/load.log" LIDFOX_LOG="$tmp/lidfox.log" ./src/lidfox report --last --json)
PYTHONOPTIMIZE=0 /usr/bin/python3 - "$rep_json" <<'PY'
import json, sys
r = json.loads(sys.argv[1])
assert r["hasData"] is True
assert r["startPct"] == 95 and r["endPct"] == 73 and r["deltaPct"] == -22
assert r["phases"]["normal"]["ratePctPerHour"] == 8.0
assert r["phases"]["deep_save"]["ratePctPerHour"] == 6.0
assert r["phases"]["sleep_or_gap"]["durationSec"] == 1800
assert r["topProcesses"][0]["name"] == "node" and r["topProcesses"][0]["count"] == 2
assert r["events"]["corrections"] == 1 and r["events"]["sleepRequests"] == 1 and r["events"]["wakeGaps"] == 1
PY

rep_days=$(LIDFOX_REPORT_NOW="$tsnow" LIDFOX_BATTERY_LOG="$tmp/battery.log" LIDFOX_LOAD_LOG="$tmp/load.log" LIDFOX_LOG="$tmp/lidfox.log" ./src/lidfox report --days 7 --redact --json)
PYTHONOPTIMIZE=0 /usr/bin/python3 - "$rep_days" <<'PY'
import json, sys
r = json.loads(sys.argv[1])
assert r["mode"] == "days" and r["days"] == 7
assert r["phases"]["normal"]["durationSec"] == 10800
assert r["topProcesses"][0]["name"] == "process_1"
PY

rep_zh=$(LIDFOX_BATTERY_LOG="$tmp/battery.log" LIDFOX_LOAD_LOG="$tmp/load.log" LIDFOX_LOG="$tmp/lidfox.log" ./src/lidfox report --last --lang zh)
[[ "$rep_zh" == *"LidFox · 合盖分析报告"* && "$rep_zh" == *"深度节能: 1h00m (-6%) 6.0%/h"* ]]

rep_empty=$(LIDFOX_BATTERY_LOG="$tmp/missing.log" LIDFOX_LOAD_LOG="$tmp/missing.load" LIDFOX_LOG="$tmp/missing.daemon" ./src/lidfox report --json)
[[ "$rep_empty" == *'"hasData":false'* ]]

echo 'PASS sleep report'

# 排除开盖事件、同一快照的同名进程和开盖充电。
echo '2026-12-30 10:00:00 [ERROR] outside' >> "$tmp/lidfox.log"
echo '2026-12-30 10:00:00 top_cpu_ge20= | name=outside cpu=70% rss_kib=1024' >> "$tmp/load.log"
for i in {1..8}; do
  echo "2026-12-30 23:46:0$i top_cpu_ge20= | name=node cpu=60% rss_kib=512 | name=node cpu=38% rss_kib=768" >> "$tmp/load.log"
done
mv "$tmp/load.log" "$tmp/load.log.6"
export LIDFOX_BATTERY_LOG="$tmp/battery.log" LIDFOX_LOAD_LOG="$tmp/load.log" LIDFOX_LOG="$tmp/lidfox.log" LIDFOX_REPORT_NOW="$tsnow"
rep=$(./src/lidfox report --days 7 --json)
PYTHONOPTIMIZE=0 /usr/bin/python3 - "$rep" <<'PY'
import json, sys
r = json.loads(sys.argv[1])
assert r["deltaPct"] == -28 and r["events"]["errors"] == 0
assert r["loadSamples"] == 10 and r["topProcesses"][0]["count"] == 10
assert r["topProcesses"][0]["frequent"] and not r["topProcesses"][1]["frequent"]
assert "outside" not in sys.argv[1]
PY
if ./src/lidfox report --days -1 2>/dev/null; then exit 1; fi
cat > "$tmp/battery.log" <<'LOG'
2026-12-30 11:00:00 reason=wake_gap source=Battery duration=1h00m00s start=95% end=90% delta=-5
2026-12-30 11:10:00 reason=wake_gap source=Battery duration=10m00s start=90% end=89% delta=-1 phase=sleep_or_gap
2026-12-30 11:11:00 reason=lid_open_or_unknown source=Battery duration=1m00s start=89% end=89% delta=0 phase=paused
LOG
rep=$(./src/lidfox report --json)
PYTHONOPTIMIZE=0 /usr/bin/python3 - "$rep" <<'PY'
import json, sys
p = json.loads(sys.argv[1])["phases"]
assert p["legacy"]["durationSec"] == 3600 and p["normal"]["durationSec"] == 0
assert p["sleep_or_gap"]["batteryDelta"] == -1 and p["sleep_or_gap"]["ratePctPerHour"] is None
assert p["other"]["durationSec"] == 60
PY
echo 'PASS closed-lid boundaries'
