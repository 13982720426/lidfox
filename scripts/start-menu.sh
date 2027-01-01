#!/bin/bash
# 安装器以 root 运行，只在当前桌面用户的会话中启动菜单栏。
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
uid=$(stat -f %u /dev/console)
[[ "$uid" =~ ^[0-9]+$ ]] && ((uid >= 501)) || exit 0
launchctl print "gui/$uid" >/dev/null 2>&1 || exit 0
pattern='^/(Applications|Library/PrivilegedHelperTools/org[.]lidfox[.]daemon)/LidFox[.]app/Contents/MacOS/LidFox( |$)'
if pgrep -u "$uid" -f "$pattern" >/dev/null; then
  pkill -TERM -u "$uid" -f "$pattern" || :
  for _ in {1..20}; do
    pgrep -u "$uid" -f "$pattern" >/dev/null || break
    sleep 0.2
  done
  if pgrep -u "$uid" -f "$pattern" >/dev/null; then exit 1; fi
fi
launchctl asuser "$uid" /usr/bin/sudo -n -H -u "#$uid" /usr/bin/open -g /Applications/LidFox.app
