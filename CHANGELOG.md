# Changelog

All notable changes to LidFox are documented in this file.

## [Unreleased]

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
