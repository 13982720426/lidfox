# Changelog

All notable changes to LidFox are documented in this file.

## [Unreleased]

- Add best-effort AC plug wake boost (`WAKE_ON_AC_PLUG=1` + `lidfox-wake`) to assert user activity immediately when macOS triggers a brief wake notification on charger plug-in.

## [1.6.0] - 2027-01-01

- Add a shared CLI and menu keep-awake timer with automatic policy restoration, single-prompt timed sessions, and battery and thermal safeguards.
- Add `lidfox report` (`--last`, `--days N`, `--json`, `--redact`, `--lang`), `lidfox_report` MCP tool, and Doctor tab `Last / 7 Days` report view.
- Add `lidfox hold -- <command...>` and `TRIGGER_PROCESSES` (with native `.app` picker in Settings) for automatic temporary keep-awake while commands or apps run.
- Add `SCHEDULE_MODE` (`off` / `quiet-hours` / `work-hours`) with `SCHEDULE_START` and `SCHEDULE_END` (cross-midnight supported).
- Add in-app GitHub Release update check with `.pkg` download, `.sha256` verification, and `.github/workflows/release.yml` tag automation.

## [1.5.1] - 2026-12-31

- Launch the menu app as the active desktop user after full installation or upgrade.

- Batch lid, time and thermal reads. Reduce hidden menu polling while retaining lock checks.
- Split closed-lid discharge by phase and sampling gaps. Add rotating admin-only CPU snapshots.

## [1.5.0] - 2026-12-30

### Added
- **PKG Installer & Standard Paths (`scripts/build-pkg.sh`, `scripts/pkg/postinstall`, `.github/workflows/release.yml`)**: Builds non-relocatable `LidFox-<version>-<arch>.pkg` + `.sha256` installing `/Applications/LidFox.app`, `/Library/PrivilegedHelperTools/org.lidfox.daemon`, `/Library/LaunchDaemons`, and global `/usr/local/bin/lidfox` symlink while preserving `config.conf` on upgrade. Supports `scripts/install.sh --cli-only`.
- **Launch at Login (`SMAppService.mainApp`)**: Default-enabled **Launch at Login** toggle in Settings with `.requiresApproval` System Settings shortcut.
- **Minimalist App & Menu Bar Iconography (`config/AppIcon.icns`, `FoxMenuIcon`)**: Custom macOS squircle icon and matching template menu bar icon (fox ears over closed lid bar).
- **2% One-Way Battery Hysteresis (`BATTERY_HYSTERESIS=2`)**: Integrated into the Bash daemon (`src/lidfox`), `config/config.conf`, `LidFoxApp.swift` Advanced Settings, and `tests/policy.sh`.
- **Travel Mode & Battery Preset**: `sudo lidfox travel` and menu bar **Travel** button (auto-resumes on lid open), plus **Battery / 长续航** preset (`lid-off`, `100%` / `100%` on battery, keeps awake on AC).
- **Diagnostics Export & Uninstall Entry**: `lidfox doctor --export` plus **Export Diagnostics** and **Uninstall** actions in menu bar Advanced Settings.
- **macOS 13.0 Unified Target**: `Makefile` compiles all Swift binaries with `-target $(ARCH)-apple-macos13.0` matching `LSMinimumSystemVersion=13.0`.

## [1.4.1] - 2026-12-30

### Added
- Immediate Lock Screen button (`⌘L` shortcut in menu bar) and default-enabled **Lock Screen on Lid Close** toggle powered by instant IOKit `IOPMrootDomain` clamshell notifications.
- `daemonStatus` field (`RUNNING`, `AWAITING_HEARTBEAT`, `STALE`, `STOPPED`) in `doctor --json`, plus `effective.source` and structured JSON assertions in `tests/cli.sh`.

### Fixed & Improved
- `status --json` now separates raw `configured.deepSaveThreshold` from `effective` thresholds, and `report_field` matches exact token boundaries.
- Menu bar UI (`LidFox.app`):
  - Distinguishes `running`, `awaitingHeartbeat`, `stale`, `stopped`, and `unknown` daemon states and marks offline next-transition hints as simulated.
  - Replaced `onChange(of:perform:)` with binding-based tab handling to eliminate macOS 14+ deprecation warnings.
  - Rebuilt numeric input fields for free deletion/typing, empty-field save blocking, and 1% boundary-clamping steppers.
  - Defaulted both Daily and Remote presets to `always-on` display mode for reliable headless remote desktop sessions.
  - Folded infrequent settings (Thermal Guard, Check Interval, Sleep Grace) into collapsible Advanced Settings, simplified `?` help text, tightened popover height, and shortened bottom action label to `Quit`.
- Removed stale `v1.3.0` behavior qualifiers from `README.md`, `README.zh-CN.md`, and `SECURITY.md`, and updated `COMPATIBILITY.md`.

## [1.4.0] - 2026-12-29

### Added
- Display policy decoupling via `DISPLAY_MODE` (`always-on`, `system`, `lid-off`) and user-session `lidfox display {mode|off|wake}` commands.
- Structured read-only CLI commands: `lidfox status --json`, `lidfox explain [--json]`, and `lidfox doctor [--json]` (with external `pmset -g assertions` conflict checks).
- Interactive bilingual SwiftUI menu bar app preview (`LidFox.app` via `lidfox menu`) with overview, settings (including `?` help popovers and presets), and diagnostics tabs.
- Read-only `stdio` MCP server preview (`lidfox-mcp` via `lidfox mcp`).
- Foundational Swift modules and test suites (`LidFoxCore.swift` with 513-case dual-engine parity, `LidFoxControl.swift`, `LidFoxScheduler.swift`, `LidFoxPower.swift`).
- Compatibility matrix (`COMPATIBILITY.md`) and `CHANGELOG.md`.

### Changed
- `scripts/install.sh` and `lidfox uninstall` now deploy, back up, roll back, and clean up `LidFox.app` and all Swift helper binaries.
- `src/lidfox-watchdog` verifies `/lidfox` process identity on PID fallback checks.
- Aligned `README.md` and `README.zh-CN.md` with v1.4.0 commands, dual-threshold semantics, and on-device verification scope.

## [1.3.0] - 2026-12-29

### Added
- Independent Watchdog daemon (`org.lidfox.watchdog`) with heartbeat monitoring, `bad_since` missing/corrupt heartbeat recovery, post-wake grace period, and automatic `SleepDisabled=0` / `deep.original` restoration.
- Two-stage battery policy via `DEEP_SAVE_THRESHOLD` and `LOW_BATTERY_THRESHOLD` (`effective_deep = max(DEEP_SAVE_THRESHOLD, LOW_BATTERY_THRESHOLD)`).
- Dual-daemon deployment health check (`scripts/health.sh` and `tests/health.sh`) and `lidfox version` command.
- Bilingual `tools/sleep-report.awk` (English default, `-v lang=zh` for Chinese).
- Community templates and policies: `CONTRIBUTING.md`, `SECURITY.md`, and GitHub issue templates.

### Changed
- `sync_deep` re-verifies real `battery_profile()` every 30s and retries failed Deep Save transitions up to 3 additional times.
- `heartbeat_write` failure now releases display assertions, resets `SleepDisabled=0`, and restores the battery profile to avoid conflicting with Watchdog.
- Unified version reporting across `src/lidfox`, `scripts/install.sh`, and `lidfox status`.
