#!/bin/bash
# 先在普通用户下执行 make test，再由管理员安装。
set -e
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
[[ $EUID == 0 ]] || exit 1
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
[[ -x build/thermal-check ]] || { echo 'Run make test first' >&2; exit 1; }
./src/lidfox validate config/config.conf
plutil -lint "config/$label.plist"
plutil -lint "config/$watchdog_label.plist"
[[ ! -L "$base" && ! -L "$plist" && ! -L "$watchdog_plist" ]] || exit 1
if [[ -d "$base" && ! -f "$base/original" ]]; then echo "Incomplete previous installation"; exit 1; fi
umask 077
backup=$(mktemp -d /private/var/tmp/lidfox-backup.XXXXXXXX)
umask 022
mkdir -p "$base"
[[ ! -L "$base" && $(stat -f %u "$base") == 0 ]] || exit 1
chmod 755 "$base"
old=0
if launchctl print system/$label >/dev/null 2>&1; then old=1; fi
for file in "$base/original" "$base/lidfox" "$base/lidfox-watchdog" "$base/thermal-check" "$base/config.conf" "$plist" "$watchdog_plist"; do
  if [[ -f "$file" ]]; then cp -p "$file" "$backup/"; fi
done
pmset -g | awk '$1=="SleepDisabled"{print $2}' > "$backup/current"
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
  for file in "$base/original" "$base/lidfox" "$base/lidfox-watchdog" "$base/thermal-check" "$base/config.conf" "$plist" "$watchdog_plist"; do
    if [[ -f "$backup/${file##*/}" ]]; then cp -p "$backup/${file##*/}" "$file"
    else [[ ! -f "$file" ]] || unlink "$file"; fi
  done
  rm -f "$base/watchdog.heartbeat" "$base/watchdog.heartbeat.new"
  if ((old)) || [[ -x "$base/lidfox" && -f "$plist" ]]; then
    start_one "$label" "$plist"
    if [[ -f "$watchdog_plist" ]]; then start_one "$watchdog_label" "$watchdog_plist"; fi
  else
    rm -f "$base/heartbeat" "$base/heartbeat.new"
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
install -o root -g wheel -m 755 src/lidfox src/lidfox-watchdog build/thermal-check "$base/"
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
