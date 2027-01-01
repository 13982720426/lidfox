#!/bin/bash
# 先在普通用户下执行 make test，再由管理员安装。
set -e
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
[[ $EUID == 0 ]] || exit 1
cli_only=0
if [[ "${1:-}" == "--cli-only" ]]; then cli_only=1; fi
cd "$(dirname "$0")"
label=org.lidfox.daemon
watchdog_label=org.lidfox.watchdog
base=/Library/PrivilegedHelperTools/$label
plist=/Library/LaunchDaemons/$label.plist
watchdog_plist=/Library/LaunchDaemons/$watchdog_label.plist
cd ..
source scripts/health.sh
expected=$(./src/lidfox version)
# 已安装的同类守护服务会竞争全局休眠开关。
for candidate in /Library/LaunchDaemons/*[Ll]id[Gg]uard*.plist; do
  [[ ! -e "$candidate" ]] || { echo "Conflicting daemon: $candidate" >&2; exit 1; }
done
swift_bins=(thermal-check lidfox-core lidfox-ctl lidfox-sched lidfox-power lidfox-mcp lidfox-wake)
for b in "${swift_bins[@]}"; do
  [[ -x "build/$b" ]] || { echo "Run make test first (missing build/$b)" >&2; exit 1; }
done
if ((!cli_only)); then
  [[ -x "build/LidFox.app/Contents/MacOS/LidFox" ]] || { echo "Run make test first (missing build/LidFox.app)" >&2; exit 1; }
fi
./src/lidfox validate config/config.conf
plutil -lint "config/$label.plist"
plutil -lint "config/$watchdog_label.plist"
[[ ! -L "$base" && ! -L "$plist" && ! -L "$watchdog_plist" ]] || exit 1
if [[ -d "$base" && ! -f "$base/original" ]]; then echo "Incomplete previous installation"; exit 1; fi
current_sleep_flag=$(pmset -g | awk '$1=="SleepDisabled"{print $2}')
grep -Eq '^[01]$' <<< "$current_sleep_flag" || { echo "Unable to read SleepDisabled" >&2; exit 1; }
umask 077
backup=$(mktemp -d /private/var/tmp/lidfox-backup.XXXXXXXX)
printf '%s\n' "$current_sleep_flag" > "$backup/current"
umask 022
mkdir -p "$base"
[[ ! -L "$base" && $(stat -f %u "$base") == 0 ]] || exit 1
chmod 755 "$base"
old=0
if launchctl print system/$label >/dev/null 2>&1; then old=1; fi
managed_files=("$base/original" "$base/lidfox" "$base/lidfox-watchdog" "$base/lidfox-report.py" "$base/config.conf" "$plist" "$watchdog_plist")
for b in "${swift_bins[@]}"; do
  managed_files+=("$base/$b")
done
for file in "${managed_files[@]}"; do
  if [[ -f "$file" ]]; then cp -p "$file" "$backup/"; fi
done
if [[ -d "/Applications/LidFox.app" ]]; then cp -Rp "/Applications/LidFox.app" "$backup/Applications-LidFox.app"; fi
if [[ -d "$base/LidFox.app" ]]; then cp -Rp "$base/LidFox.app" "$backup/LidFox.app"; fi
# bootout 异步退出。等待旧实例完全移除，再有限次重试注册。
stop_one(){
  local svc=$1
  if launchctl print system/$svc >/dev/null 2>&1; then
    launchctl bootout system/$svc || return 1
    for i in {1..12}; do
      sleep 1
      if ! launchctl print system/$svc >/dev/null 2>&1; then return 0; fi
    done
    return 1
  fi
}
stop_service(){
  stop_one "$watchdog_label" || return 1
  stop_one "$label" || return 1
}
start_one(){
  local svc=$1 svc_plist=$2
  for i in {1..5}; do
    if launchctl bootstrap system "$svc_plist"; then return 0; fi
    sleep 2
    if launchctl print system/$svc >/dev/null 2>&1; then launchctl kickstart -k system/$svc; return $?; fi
  done
  return 1
}
start_service(){
  start_one "$label" "$plist" || return 1
  start_one "$watchdog_label" "$watchdog_plist" || return 1
}
rollback(){
  trap - EXIT
  set +e
  stop_service
  for file in "${managed_files[@]}"; do
    if [[ -f "$backup/${file##*/}" ]]; then cp -p "$backup/${file##*/}" "$file"
    else [[ ! -f "$file" ]] || unlink "$file"; fi
  done
  rm -rf "$base/LidFox.app" /Applications/LidFox.app
  if [[ -d "$backup/Applications-LidFox.app" ]]; then cp -Rp "$backup/Applications-LidFox.app" /Applications/LidFox.app; fi
  if [[ -d "$backup/LidFox.app" ]]; then cp -Rp "$backup/LidFox.app" "$base/LidFox.app"; fi
  rm -f "$base/watchdog.heartbeat" "$base/watchdog.heartbeat.new"
  if ((old)) || [[ -x "$base/lidfox" && -f "$plist" ]]; then
    start_one "$label" "$plist"
    if [[ -f "$watchdog_plist" ]]; then start_one "$watchdog_label" "$watchdog_plist"; fi
  else
    rm -f "$base/heartbeat" "$base/heartbeat.new"
    if [[ -L /usr/local/bin/lidfox && "$(readlink /usr/local/bin/lidfox)" == "$base/lidfox" ]]; then rm -f /usr/local/bin/lidfox; fi
    pmset -a disablesleep "$(cat "$backup/current")"
  fi
  rmdir "$base" 2>/dev/null || :
  echo "部署失败，已尝试回滚，备份 $backup" >&2
  exit 1
}
grep -Eq '^[01]$' "$backup/current" || exit 1
trap rollback EXIT
stop_service
if [[ ! -f "$base/original" ]]; then install -m 600 "$backup/current" "$base/original"; fi
install -o root -g wheel -m 755 src/lidfox src/lidfox-watchdog build/thermal-check build/lidfox-core build/lidfox-ctl build/lidfox-sched build/lidfox-power build/lidfox-mcp "$base/"
install -o root -g wheel -m 644 tools/lidfox-report.py "$base/lidfox-report.py"
rm -rf "$base/LidFox.app"
if ((!cli_only)); then
  rm -rf /Applications/LidFox.app
  cp -R build/LidFox.app /Applications/LidFox.app
  chown -R root:wheel /Applications/LidFox.app
fi
mkdir -p /usr/local/bin
ln -sfn "$base/lidfox" /usr/local/bin/lidfox
if [[ ! -f "$base/config.conf" ]]; then install -o root -g wheel -m 644 config/config.conf "$base/config.conf"; fi
install -o root -g wheel -m 644 "config/$label.plist" "$plist"
install -o root -g wheel -m 644 "config/$watchdog_label.plist" "$watchdog_plist"
"$base/lidfox" validate
"$base/thermal-check"
start_service
verify_services "$base" "$expected" "$backup/check" || exit 1
trap - EXIT
echo "系统部署成功，备份 $backup"
head -3 "$backup/check"
if ((!cli_only)); then
  /bin/bash scripts/start-menu.sh || echo "请手动打开 /Applications/LidFox.app" >&2
fi
