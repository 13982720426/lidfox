#!/bin/bash
set -eu
cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# shellcheck source=src/lidfox
source src/lidfox

cfg="$tmp/config.conf"
core="build/lidfox-core"
checks=0

# 1. Config validation parity
"$core" validate config/config.conf

for bad in \
  "LOW_BATTERY_THRESHOLD=101" \
  "DISPLAY_MODE=invalid" \
  "THERMAL_THRESHOLD=2
THERMAL_RESUME_THRESHOLD=2" \
  "LOW_BATTERY_THRESHOLD=20
LOW_BATTERY_THRESHOLD=30" \
  "UNKNOWN_KEY=1"
do
  printf '%s\n' "$bad" > "$cfg"
  if parse_config "$bad" >/dev/null 2>&1; then
    echo "FAIL: bash accepted bad config: $bad" >&2; exit 1
  fi
  if "$core" validate "$cfg" 2>/dev/null; then
    echo "FAIL: swift accepted bad config: $bad" >&2; exit 1
  fi
  checks=$((checks + 1))
done

# 2. Power parsing parity
for sample in \
  $'Now drawing from '\''AC Power'\''\n -InternalBattery-0 (id=1) 100%; charging;' \
  $'Now drawing from '\''Battery Power'\''\n -InternalBattery-0 (id=1) 20%; discharging;' \
  $'Now drawing from '\''Battery Power'\''\n -InternalBattery-0 (id=1) 78%; discharging;' \
  "No battery info"
do
  bash_p=$(parse_power "$sample")
  swift_p=$(printf '%s\n' "$sample" | "$core" parse-power)
  if [[ "$bash_p" != "$swift_p" ]]; then
    echo "FAIL parse_power parity: bash='$bash_p' swift='$swift_p'" >&2
    exit 1
  fi
  checks=$((checks + 1))
done

# 3. Full policy decision parity across display modes & two-stage thresholds
for dmode in always-on system lid-off; do
  cat > "$cfg" <<EOF
LOW_BATTERY_THRESHOLD=20
DEEP_SAVE_THRESHOLD=40
DISPLAY_MODE=$dmode
ENABLE_DEEP_SAVE=1
ENABLE_ACTIVE_SLEEP=1
EOF
  load_config "$cfg"

  for src in AC Battery Unknown; do
    for pct in -1 15 20 35 40 41 90; do
      for lid in Yes No; do
        for therm in 0 1; do
          for paused in 0 1; do
            read -r want reason <<< "$(evaluate_policy "$src" "$pct" "$therm" "$paused")"
            if should_keep_display_awake; then b_disp=1; else b_disp=0; fi
            if (( !paused && ENABLE_DEEP_SAVE )) && deep_eligible "$src" "$pct" "$lid"; then b_deep=1; else b_deep=0; fi
            if (( !paused )) && eligible "$src" "$pct" "$lid"; then b_sleep=1; else b_sleep=0; fi
            bash_res="$want $reason $b_disp $b_deep $b_sleep"

            swift_res=$("$core" eval --config "$cfg" --power "$src" --pct "$pct" --lid "$lid" --thermal "$therm" --paused "$paused")
            if [[ "$bash_res" != "$swift_res" ]]; then
              echo "FAIL parity ($dmode $src $pct $lid therm=$therm paused=$paused): bash='$bash_res' swift='$swift_res'" >&2
              exit 1
            fi
            checks=$((checks + 1))
          done
        done
      done
    done
  done
done

# 4. JSON output check
json_out=$("$core" eval --config "$cfg" --power Battery --pct 35 --lid Yes --thermal 0 --paused 0 --json)
plutil -convert xml1 -o /dev/null - <<< "$json_out"
[[ "$json_out" == *'"deepSaveEligible":true'* ]]
[[ "$json_out" == *'"activeSleepEligible":false'* ]]
[[ "$json_out" == *'"want":1'* ]]

echo "PASS dual-engine parity ($checks checks)"
