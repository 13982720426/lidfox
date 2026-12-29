# Contributing to LidFox

Thank you for your interest in contributing to LidFox!

## Local Development and Testing

You do not need administrator (`sudo`) privileges to build and run the test suite:

```sh
make test
```

This builds the Swift helpers (`build/thermal-check` and `build/display-monitor`), checks shell syntax (`bash -n`), validates the launchd plist (`plutil -lint`), validates `config/config.conf`, and runs all simulated policy and sleep-report tests (`tests/policy.sh` and `tests/report.sh`).

## Pull Request Guidelines

1. Keep changes focused and small.
2. Add or update simulated tests in `tests/` when changing policy, thermal, or battery-saving logic.
3. Ensure `make test` passes cleanly before opening a PR.
4. Do not commit local logs, `build/` artifacts, or machine-specific paths.
5. If your change affects system-level `pmset` behavior or `scripts/install.sh`, note how it was tested on real hardware.
