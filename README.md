# LidFox

[![macOS tests](https://github.com/13982720426/lidfox/actions/workflows/test.yml/badge.svg)](https://github.com/13982720426/lidfox/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

LidFox keeps a MacBook running with the lid closed for unattended remote access. On battery, it can reduce power use first and then request sleep to save charge for later.

[简体中文](README.zh-CN.md) · [Quick start](#quick-start) · [Compatibility](COMPATIBILITY.md) · [Default configuration](config/config.conf) · [Security and recovery](SECURITY.md)

> **v1.5.0 · Desktop App + PKG Installer + CLI Daemon + Read-Only MCP Preview.** LidFox runs as root and changes system-wide sleep settings. Keep the Mac ventilated. Pause LidFox (or use **Travel Mode**) and verify that the Mac can sleep before packing it away. Sleep disconnects remote sessions, and plugging in power may not wake the Mac.
>
> - **Shipped**: Clamshell keep-awake, two-stage Deep Save + active sleep with 2% one-way battery hysteresis (`BATTERY_HYSTERESIS=2`), thermal protection, independent Watchdog, `DISPLAY_MODE` (`always-on` / `system` / `lid-off`), Travel Mode (`lidfox travel`), `/Applications/LidFox.app` with Launch at Login (`SMAppService.mainApp`) and lid-close lock (`⌘L`), global `/usr/local/bin/lidfox`, and `.pkg` installer.
> - **Preview**: Read-only stdio MCP server (`lidfox mcp`).
> - **Foundational Swift Modules**: `LidFoxCore`, `LidFoxControl`, `LidFoxScheduler`, and `LidFoxPower` (unit-tested ahead of native daemon migration).

## Default policy

By default, LidFox checks the global `SleepDisabled` switch every five seconds and tries to correct changes that conflict with its policy. **Allowing sleep does not put the Mac to sleep.** Even a successful sleep request is not proof that the Mac slept.

| Condition (running with defaults) | LidFox action |
| --- | --- |
| AC power or battery above 20% | Keep the Mac awake and request that the display stay on. An external monitor may not turn off automatically. |
| Battery at or below 20%, lid open | Release sleep prevention, cancel pending low-battery sleep and let macOS decide when to sleep. |
| Battery at or below 20%, lid closed | Release sleep prevention, save the battery profile and try to save power. Wait 10 seconds, recheck, then request sleep if still eligible. |
| `serious` or `critical` thermal pressure | Release sleep prevention even on AC. Reassess once pressure falls to `fair` or lower. |

Opening the lid or connecting power prompts a battery profile restore on the next running check. **Opening the lid does not override low-battery protection.** After wake, LidFox waits 30 seconds by default before rechecking a pending low-battery sleep. It leaves network wake and TCP keepalive unchanged and cannot guarantee remote access.

## Quick start

### 1. Try the policy without installing

On macOS with Xcode Command Line Tools, run these commands as a regular user from the repository root:

```sh
make test
./src/lidfox version
./src/lidfox validate config/config.conf
echo "Now drawing from 'Battery Power'
 -InternalBattery-0  20%; discharging;" | ./src/lidfox test
```

These commands do not register services or change power settings. With the defaults, the last command prints `0 low_battery`: LidFox would release sleep prevention. It does not put your Mac to sleep. See [compatibility and test coverage](COMPATIBILITY.md) for what has been tried on an M4 MacBook Air and what remains unverified.

### 2. Install (PKG or Source)

**Option A — `.pkg` Installer (Recommended for most users):**

Download `LidFox-<version>-arm64.pkg` (and verify with `.sha256`) from [GitHub Releases](https://github.com/13982720426/lidfox/releases). The installer places `/Applications/LidFox.app`, `/usr/local/bin/lidfox`, `/Library/PrivilegedHelperTools/org.lidfox.daemon`, and `/Library/LaunchDaemons`, preserves existing `config.conf`, and starts both services.

> **Note:** The `.pkg` is currently unsigned/unnotarized. On first open, macOS Gatekeeper may ask you to allow it in **System Settings → Privacy & Security → Open Anyway**.

**Option B — Build and install from source:**

Review the source and use a trusted checkout. Stop other sleep managers first. The installer refuses to proceed if it finds a LidGuard system service file. **Installation starts both services immediately and at boot.** Upgrades preserve the installed configuration. Keep the backup path printed by the installer.

```sh
sudo ./scripts/install.sh            # Full App + CLI (or pass --cli-only)
lidfox status                        # Global symlink at /usr/local/bin/lidfox
```

Look for `Daemon=RUNNING`, `Watchdog=RUNNING` and `config=ok`. These show service health, not remote connectivity. Test a closed-lid connection, pause and resume locally before relying on unattended access.

### 3. Pause, resume or change settings

The commands below reuse `fox` from the previous step. Set it again if you open another terminal.

| Task | How |
| --- | --- |
| Pause / Travel | Run `sudo lidfox pause` (manual resume) or `sudo lidfox travel` (releases keep-awake immediately and auto-resumes on next lid open). |
| Resume | Run `sudo lidfox resume`. The next cycle reevaluates power, battery and thermal pressure. |
| Change thresholds | Use the menu bar **Settings** tab (presets: Daily, Remote, Saver, Battery, Server) or edit `config.conf` as administrator and run `lidfox validate`. |
| Display & diagnostics (`v1.4+`) | Run `lidfox status --json`, `lidfox explain`, `lidfox doctor`, `lidfox doctor --export`, `lidfox display mode`, `lidfox display off`, `lidfox display wake`, `lidfox menu`, or `lidfox mcp` (read-only stdio MCP preview). Set `DISPLAY_MODE` in `config.conf`: `always-on` keeps displays awake (recommended for headless remote desktop); `system` lets macOS sleep displays; `lid-off` keeps displays awake while open and releases the display assertion on lid close. |

Configuration reloads automatically. `validate` checks the format and values; it does not apply changes. If `status` shows `config=invalid`, check for duplicate keys, unknown fields and out-of-range values.

Pausing does not stop the services. While paused, the daemon still corrects external changes from `SleepDisabled=1` to `0`, and the Watchdog skips recovery.

## Two battery thresholds

On battery with the lid closed, the saving threshold is `max(DEEP_SAVE_THRESHOLD, LOW_BATTERY_THRESHOLD)`, shown as `deep_threshold` in `status`. Both default to 20%, so both stages start together. To save power earlier, edit the existing entries in the installed configuration rather than adding duplicates:

```ini
DEEP_SAVE_THRESHOLD=40
LOW_BATTERY_THRESHOLD=20
```

At **40%**, LidFox turns on Low Power Mode and turns off Power Nap while keeping the Mac awake unless another protection applies. At **20%**, it releases sleep prevention and rechecks before requesting sleep. Setting the saving threshold to 10 and the sleep threshold to 20 still starts saving at 20%. With the default `BATTERY_HYSTERESIS=2`, entering protection is strict at the threshold while exiting requires rising above `min(100, threshold + 2%)` (cleared immediately on AC power).

`ENABLE_ACTIVE_SLEEP=0` disables explicit sleep requests only. Low battery still releases sleep prevention. `ENABLE_DEEP_SAVE=0` disables battery profile changes only. Manual changes to `lowpowermode` or `powernap` during Deep Save may be overwritten by policy checks or restoration.

## Monitoring and diagnostics

- After wake, allow a heartbeat cycle before checking `status`. The Watchdog checks every 15 seconds. For a live, unpaused daemon, the hard timeout is 60 seconds plus three daemon intervals (75 seconds by default). A long sampling gap adds a 30-second wake grace period. On timeout, it attempts to clear the sleep override and restore the battery profile. **Recovery is not guaranteed.** See `/var/log/lidfox-watchdog.log`.
- While saving, LidFox checks the battery profile on the first cycle after each 30-second interval. If applying Deep Save fails, it retries up to three more times, then waits for the saving condition to clear. If restoration fails, it retains the snapshot and keeps retrying.
- Installation checks the running version, configuration, stable PIDs and advancing Watchdog heartbeats. On deployment check failure, the installer attempts rollback. Verify both services and actual power settings afterward.

The main and battery logs at `/var/log/lidfox.log` and `/var/log/lidfox-battery.log` rotate at 1 MiB by default, keeping five archives each. Run the display check in a graphical session. Replace the sample dates with your local time range:

```sh
./build/display-monitor --once
pmset -g log | awk -v start="2026-01-01 22:00:00" -v end="2026-01-02 08:00:00" -f tools/sleep-report.awk
```

The display tool reads main-display metadata, not screen contents. Without `--once` it logs to `~/Library/Logs/LidFox-display.log` until stopped. The sleep report uses paired events and approximate charge readings; clock changes can skew durations. Matching timestamps do not prove causation. Add `-v lang=zh` for Chinese. `status` includes recent logs: redact device IDs, personal paths and private details before sharing.

## Removal and recovery

Uninstall stops both services, removes the installed configuration and attempts to restore the battery settings and the sleep switch from **before the first installation**. Logs and installer backups remain. If the original value was `1`, sleep may still be disabled.

```sh
sudo /Library/PrivilegedHelperTools/org.lidfox.daemon/lidfox uninstall
```

If recovery fails, keep `deep.original` and the installer backup. Only after stopping the services, if you need to allow sleep, run `sudo pmset -a disablesleep 0` and verify with `pmset -g`. This does not restore the battery profile. See [safe recovery](SECURITY.md#safe-recovery).

## Development and related work

LidFox grew out of a need to run a closed MacBook as an unattended workstation without draining the battery. It uses the [MIT license](LICENSE).

For other approaches, see [jayden0903/LidOn](https://github.com/jayden0903/LidOn) and [aermin/LidGuard](https://github.com/aermin/LidGuard). These are related projects, not a list of dependencies. Record the provenance of any reused material [separately](CONTRIBUTING.md#third-party-material).

## Roadmap

- Native Swift daemon and XPC migration
- Task-based keep-awake sessions and scheduling
- Scheduled wake and safe shutdown
- Signed and notarized distribution

[Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Compatibility](COMPATIBILITY.md)
