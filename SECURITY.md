# Security Policy

LidFox runs as a `root` LaunchDaemon (`org.lidfox.daemon`) and modifies system-wide power management settings (`pmset`), so security and safe recovery are critical.

## Reporting a Vulnerability

If you discover a security issue (such as privilege escalation, unsafe file permissions, symlink attacks, or unrecoverable sleep-lock bugs), please **do not** open a public issue.

Instead, report it privately via GitHub Security Advisories (once the repository is public) or contact the maintainer directly.

## Safe Recovery

If the daemon ever stops unexpectedly while sleep is disabled, you can restore normal system sleep locally with:

```sh
sudo pmset -a disablesleep 0
```
