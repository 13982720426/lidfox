#!/bin/bash
# 由安装器或隔离测试加载。一次注册成功不足以证明巡检循环正常。
verify_services(){
  local dir=$1 expected=$2 out=$3 first='' pair beat pid previous ts report i
  for ((i=0; i<40; i++)); do
    sleep 1
    if ! "$dir/lidfox" status > "$out"; then
      [[ -z "$first" ]] || return 1
      continue
    fi
    read -r ts report < "$dir/heartbeat" || return 1
    read -r beat pid < "$dir/watchdog.heartbeat" || return 1
    [[ "$report" == *" version=$expected "* && "$report" == *" config=ok "* ]] || return 1
    [[ "$beat" =~ ^[1-9][0-9]{0,10}$ ]] || return 1
    pair="${report%% *} $pid"
    if [[ -z "$first" ]]; then
      first=$pair previous=$beat
    elif [[ "$pair" != "$first" ]]; then
      return 1
    elif ((beat > previous)); then
      return 0
    fi
  done
  return 1
}
