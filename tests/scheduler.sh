#!/bin/bash
set -eu
cd "$(dirname "$0")/.."

# 1. Scheduler engine self-tests (leases, kill -9, temp overrides, cross-midnight, missed sleep)
build/lidfox-sched --self-test

# 2. One-way battery hysteresis sequence (DEEP_SAVE_THRESHOLD=40, LOW_BATTERY_THRESHOLD=20, HYSTERESIS=2)
got=$(build/lidfox-core eval-hysteresis <<'SEQ'
Battery 41 Yes 40 20 2
Battery 40 Yes 40 20 2
Battery 41 Yes 40 20 2
Battery 42 Yes 40 20 2
Battery 21 Yes 40 20 2
Battery 20 Yes 40 20 2
Battery 21 Yes 40 20 2
Battery 22 Yes 40 20 2
Battery 20 Yes 40 20 2
AC 20 Yes 40 20 2
Battery 25 Yes 40 20 2
Battery 20 Yes 40 20 2
Battery 20 No 40 20 2
SEQ
)

want=$'0 0\n1 0\n1 0\n0 0\n1 0\n1 1\n1 1\n1 0\n1 1\n0 0\n1 0\n1 1\n0 1'
if [[ "$got" != "$want" ]]; then
  echo "FAIL hysteresis sequence:" >&2
  echo "got:" >&2; echo "$got" >&2
  echo "want:" >&2; echo "$want" >&2
  exit 1
fi

echo "PASS hysteresis 13-step sequence"

# 3. Hysteresis exit cap at min(100, threshold + hysteresis): 99% + 2 -> exits at 100%
cap_got=$(build/lidfox-core eval-hysteresis <<'SEQ'
Battery 99 Yes 99 99 2
Battery 100 Yes 99 99 2
SEQ
)
cap_want=$'1 1\n0 0'
[[ "$cap_got" == "$cap_want" ]] || { echo "FAIL hysteresis 100% cap: $cap_got" >&2; exit 1; }
echo "PASS hysteresis 100% cap"
