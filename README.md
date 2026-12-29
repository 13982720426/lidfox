# LidFox

[![macOS tests](https://github.com/13982720426/lidfox/actions/workflows/test.yml/badge.svg)](https://github.com/13982720426/lidfox/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A macOS command-line daemon for turning a closed MacBook into an unattended remote workstation while reserving battery for later.

[简体中文](README.zh-CN.md) · [Configuration](config/config.conf) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md)

**Experimental · No GUI.** LidFox runs as root and changes system-wide sleep settings. Keep your Mac ventilated. Pause before packing it away. Sleep stops remote access, and connecting power may not wake a sleeping Mac. Test locally before relying on remote access.

## Why LidFox?

Most clamshell tools are built for temporary, manual sessions. LidFox is designed for **long-running, unattended remote access**:

- **Self-correcting:** Automatically re-applies `SleepDisabled` if macOS or another process resets it.
- **Battery-aware:** Keeps the Mac awake on AC or above your threshold, then enables Low Power Mode, disables Power Nap, and actively triggers sleep below the threshold.
- **Automatic recovery:** Restores your original battery profile (`lowpowermode` / `powernap`) as soon as you open the lid or plug in power.
- **Thermal safety:** Releases sleep prevention under `serious` or `critical` thermal pressure and resumes once cooled down.

## Default policy

| Condition | Action |
| --- | --- |
| AC power or battery above 20% | Check every 5 seconds, correct sleep prevention and maintain a display assertion, even with the lid open |
| Battery at or below 20%, lid open | Release assertions and allow normal sleep |
| Battery at or below 20%, lid closed | Save battery settings, enable Low Power Mode, disable Power Nap and request sleep after a 10-second recheck |
| Serious thermal pressure | Release sleep prevention until pressure falls to fair or below |

Opening the lid or connecting AC restores saved battery settings on the next running check. LidFox leaves network wake and TCP keepalive unchanged. It cannot guarantee Wi-Fi availability or remote display support. Power settings and effects vary by Mac and OS.

## Two battery thresholds

On battery with the lid closed, the effective saving threshold is the larger of `DEEP_SAVE_THRESHOLD` and `LOW_BATTERY_THRESHOLD`. Both default to 20. To save power earlier, edit the existing entries in the installed configuration.

```ini
DEEP_SAVE_THRESHOLD=40
LOW_BATTERY_THRESHOLD=20
```

From 40% down to just above 20%, LidFox keeps sleep prevention on while saving power unless a safety override applies. At 20% or below, it releases prevention and requests sleep after the grace period. A saving threshold of 10 with a sleep threshold of 20 still starts saving at 20. Disabling active sleep does not disable power saving. Disable each feature separately.

## Monitoring and recovery

- `./src/lidfox version` prints the release version. The installed `status` command checks both launchd PIDs and their heartbeats. Look for `Daemon=RUNNING`, `Watchdog=RUNNING`, and `deep_threshold` (effective value). After wake, allow a check cycle for heartbeats to refresh.
- The watchdog checks every 15 seconds. If a live daemon has no usable heartbeat for 60 seconds plus three daemon intervals (75 seconds by default), it releases sleep prevention and attempts battery restoration. A long sampling gap gives a 30-second wake grace period. See `/var/log/lidfox-watchdog.log`.
- While saving, LidFox verifies the battery profile every 30 seconds or on the next cycle. After an application failure it retries up to three times, then waits for the saving condition to clear. Restoration failures continue to retry.
- Installation checks the running version, configuration, stable PIDs and two watchdog pulses. Failed checks trigger rollback. Keep the backup path printed by the installer.

## Build and test

Use macOS with Xcode Command Line Tools. The original policy was developed on an M4 MacBook Air. The standalone installer still needs on-device validation.

```sh
make test
echo "Now drawing from 'Battery Power'
 -InternalBattery-0  20%; discharging;" | ./src/lidfox test
```

These commands need no administrator privileges. Tests use simulated power, lid, thermal and sleep operations. The example prints `0 low_battery`.

## Install only on a dedicated test Mac first

Review the source and build from a trusted checkout. Stop other sleep managers first. The installer refuses an existing LidGuard launch daemon. Installation starts LidFox immediately and at boot. Reinstalling preserves the installed configuration.

```sh
sudo ./scripts/install.sh
fox=/Library/PrivilegedHelperTools/org.lidfox.daemon/lidfox
"$fox" status
sudo "$fox" pause
sudo "$fox" resume
```

Edit the installed `config.conf` beside the executable as root. Validate with `"$fox" validate`. Changes are read each cycle. Set `ENABLE_DEEP_SAVE=0` to keep active sleep without changing the battery profile. Avoid changing that profile while deep saving is active because restoration reapplies the saved values.

## Diagnostics and removal

Logs rotate at 1 MiB by default under `/var/log/lidfox.log` and `/var/log/lidfox-battery.log`. Run `./build/display-monitor --once` in a graphical session for a display snapshot. Without that flag it logs display metadata to `~/Library/Logs/LidFox-display.log` until stopped.

```sh
pmset -g log | awk -v start="2026-01-01 22:00:00" -v end="2026-01-02 08:00:00" -f tools/sleep-report.awk
```

Replace the local dates (add `-v lang=zh` for Chinese output). The report uses paired events and approximate charge readings. A matching scheduled task alone does not prove causation. Avoid intervals crossing clock changes.

To remove the daemon and installed configuration, run the following. Logs and installer backups remain. The original sleep flag is restored.

```sh
sudo /Library/PrivilegedHelperTools/org.lidfox.daemon/lidfox uninstall
```

If the daemon fails, check `pmset -g` locally. A persistent sleep override may outlive the process. If you need to allow sleep immediately after stopping the daemon, run `sudo pmset -a disablesleep 0`. Retain any `deep.original` file until battery settings have been restored.
