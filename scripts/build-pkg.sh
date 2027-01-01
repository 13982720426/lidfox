#!/bin/bash
set -eu
cd "$(dirname "$0")/.."

version=$(./src/lidfox version)
arch=$(uname -m)
pkg_name="LidFox-${version}-${arch}.pkg"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

root="$stage/root"
scripts_dir="$stage/scripts"
mkdir -p "$root/Applications" "$root/Library/PrivilegedHelperTools/org.lidfox.daemon" "$root/Library/LaunchDaemons" "$scripts_dir"

[[ -x build/LidFox.app/Contents/MacOS/LidFox ]] || { echo "Run make test first" >&2; exit 1; }
cp -R build/LidFox.app "$root/Applications/LidFox.app"
install -m 755 src/lidfox src/lidfox-watchdog build/thermal-check build/lidfox-core build/lidfox-ctl build/lidfox-sched build/lidfox-power build/lidfox-mcp build/lidfox-wake "$root/Library/PrivilegedHelperTools/org.lidfox.daemon/"
install -m 644 tools/lidfox-report.py "$root/Library/PrivilegedHelperTools/org.lidfox.daemon/lidfox-report.py"
install -m 644 config/config.conf "$root/Library/PrivilegedHelperTools/org.lidfox.daemon/config.default.conf"
install -m 644 config/org.lidfox.daemon.plist "$root/Library/LaunchDaemons/org.lidfox.daemon.plist"
install -m 644 config/org.lidfox.watchdog.plist "$root/Library/LaunchDaemons/org.lidfox.watchdog.plist"
install -m 755 scripts/start-menu.sh "$scripts_dir/start-menu.sh"
install -m 755 scripts/pkg/postinstall "$scripts_dir/postinstall"

pkgbuild --analyze --root "$root" "$stage/components.plist"
/usr/libexec/PlistBuddy -c "Set :0:BundleIsRelocatable false" "$stage/components.plist"

pkgbuild \
  --root "$root" \
  --component-plist "$stage/components.plist" \
  --scripts "$scripts_dir" \
  --identifier "org.lidfox.pkg" \
  --version "$version" \
  --install-location "/" \
  "build/$pkg_name"

(cd build && shasum -a 256 "$pkg_name" > "${pkg_name}.sha256")
echo "Built build/$pkg_name and build/${pkg_name}.sha256"
