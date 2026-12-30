# Changelog

All notable changes to LidFox are documented in this file.

## [Unreleased]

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
