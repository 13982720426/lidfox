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
echo 'PASS sleep report'
