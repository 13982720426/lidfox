# Contributing to LidFox

Thank you for your interest in contributing to LidFox!

## Local Development and Testing

Use macOS with Xcode Command Line Tools. From the repository root, run the suite as a regular user, **not** with `sudo`:

```sh
make test
```

The [Makefile](Makefile) builds the Swift binaries and `LidFox.app` bundle as needed, checks shell syntax, validates all three plists (`org.lidfox.daemon.plist`, `org.lidfox.watchdog.plist`, `LidFoxApp-Info.plist`) and the [default configuration](config/config.conf), then runs ten suites:

| Suite | What it checks |
| --- | --- |
| [Policy](tests/policy.sh) | Battery thresholds, display modes, thermal protection, pause, sleep rechecks, profile restoration and log rotation |
| [Sleep report](tests/report.sh) | Paired sleep and wake events and bilingual output |
| [Watchdog](tests/watchdog.sh) | Stale or unusable heartbeats, PID identity verification, wake grace, pause and recovery |
| [Deployment health](tests/health.sh) | Version checks, stable process IDs and a second Watchdog heartbeat |
| [CLI](tests/cli.sh) | `status --json`, `explain`, `doctor` 3-state health and `ENABLE_ACTIVE_SLEEP=0` semantics |
| [Core parity](tests/core_parity.sh) | 513-case dual-engine parity between Bash and `LidFoxCore.swift` |
| [Control plane](tests/control_plane.sh) | Graded auth, revision conflict, idempotency, atomic config update and Unix socket IPC |
| [Scheduler & hysteresis](tests/scheduler.sh) | Session leases, `kill -9` pruning, cross-midnight schedules and one-way battery hysteresis |
| [Power v1.6](tests/power_v16.sh) | Profile diff preview, wake ownership tracking and safe shutdown guards |
| [MCP & UI](tests/mcp_and_ui.sh) | Read-only stdio MCP JSON-RPC handling, error reporting and `LidFox.app` bundle build |

These tests do not install daemons or exercise real sleep, unattended connectivity, uninstall or rollback. Record hardware results separately in [Compatibility and validation](COMPATIBILITY.md). Never test a power transition on a remote-only machine.

## Pull Request Guidelines

1. Keep changes focused and small.
2. Add or update simulated tests in `tests/` when changing policy, thermal, or battery-saving logic.
3. Ensure `make test` passes cleanly before opening a PR.
4. Do not commit local logs, `build/` artifacts, or machine-specific paths.
5. For changes to power settings, installation or recovery, describe the hardware test and what remains unverified. Include the observed state after cleanup.
6. Keep the [English](README.md) and [Chinese](README.zh-CN.md) guides aligned with shipped behavior, and record unreleased changes in [CHANGELOG.md](CHANGELOG.md#unreleased). Check relative links, table columns and command examples.

## Third-party material

Distinguish inspiration from material included in the repository. When referencing a project, link the exact upstream repository, not just its name. For copied or adapted code, documentation, icons or other assets, record:

- the upstream URL, revision or release, and original path;
- the affected LidFox path and what was reused or changed;
- the applicable license and any required copyright, attribution or notice text.

Preserve required notices with the material or in a bundled notices file as the license requires. The [LidFox license](LICENSE) does not replace upstream terms. If permission or provenance is unclear, resolve it before including the material.

Report security concerns privately as described in the [security policy](SECURITY.md), not in a public issue or pull request.
