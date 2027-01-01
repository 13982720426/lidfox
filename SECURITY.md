# Security Policy

LidFox installs two system services, `org.lidfox.daemon` and `org.lidfox.watchdog`. They run as root and can change system-wide power settings. Review the source before installation. Do not run other sleep managers alongside LidFox.

## Version scope

This guidance covers `v1.6.0` (the CLI daemons, `/Applications/LidFox.app` menu bar app, `/usr/local/bin/lidfox`, the `.pkg` installer, and the preview read-only `lidfox-mcp` server). Please identify the exact tag or commit in a report. Release `.pkg` installers are currently unsigned/unnotarized; verify integrity with the accompanying `.sha256` file.
- **Menu bar UI (`LidFox.app`)**: reads status as the current user and invokes macOS administrator authorization prompts for configuration writes or pause/resume.
- **MCP server (`lidfox-mcp`)**: exposes read-only tools only (`lidfox_status`, `lidfox_diagnose`, `lidfox_explain`, `lidfox_battery_stats`, `lidfox_report` with redacted process names) and explicitly blocks `lidfox_shutdown`, `lidfox_uninstall`, `lidfox_disable_protection`, `shutdown.now`, `uninstall`, and `protection.disable`.

## Reporting a Vulnerability

If you discover a security issue (such as privilege escalation, unsafe file permissions, symlink attacks, or unrecoverable sleep-lock bugs), please **do not** open a public issue.

Use [GitHub private vulnerability reporting](https://github.com/13982720426/lidfox/security/advisories/new) if the repository offers “Report a vulnerability”. If the form is unavailable, use an established private channel with the maintainer. If needed, ask for a private contact without disclosing the issue publicly.

Include the LidFox version, macOS version, Mac model, affected operation, observed impact and recovery status. Redact identifiers, account names, private paths and unrelated log entries. `status` includes recent logs; do not paste it unreviewed.

## Safe Recovery

**Work at the Mac, not through your only remote connection.** Allowing sleep can disconnect you. Open the lid, keep the machine ventilated and save your work. Do not pack it away until you have confirmed it can sleep.

1. **Check first.** If installed, run the following as a regular user. Note the service states, `SleepDisabled` and the `Battery Power` values of `lowpowermode` and `powernap`.

   ```sh
   fox=/Library/PrivilegedHelperTools/org.lidfox.daemon/lidfox
   "$fox" status
   pmset -g
   pmset -g custom
   ```

2. **If the daemon responds**, run `sudo "$fox" pause`. Wait one check cycle and repeat the checks above. Look for `Pause requested`, `SleepDisabled=0` and the expected battery settings. While paused, the daemon continues to enforce `0`, while the Watchdog skips recovery. A pause marker alone does not prove restoration.

3. **If the daemon stops responding**, the Watchdog may attempt recovery only while unpaused. Check actual settings rather than relying on a timeout. Keep the installer backup and any `deep.original` snapshot. If removing LidFox, use the [documented uninstall procedure](README.md#removal-and-recovery). Uninstall removes the installed configuration and may restore an original sleep switch of `1`.

4. **Emergency override.** Only after confirming the services are stopped, and only if you intend to allow sleep system-wide, run:

   ```sh
   sudo pmset -a disablesleep 0
   pmset -g
   ```

Verify `SleepDisabled=0`. This clears the global override; it does **not** force immediate sleep, release other processes’ assertions or restore the battery profile. If the switch changes back, another service may still be active.

If battery settings are still wrong, do not guess the original values or delete the snapshot. Keep the backup and request help with a redacted summary of the observed settings and recovery steps.
