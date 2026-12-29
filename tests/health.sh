#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
source scripts/health.sh
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cat > "$dir/lidfox" <<'MOCK'
#!/bin/bash
[[ ! -f "${0%/*}/down" ]]
MOCK
chmod +x "$dir/lidfox"
echo '100 pid=123 version=test config=ok interval=5' > "$dir/heartbeat"
sleep(){
  n=$((n+1))
  echo "100 456" > "$dir/watchdog.heartbeat"
  if ((n>1)); then
    case "$mode" in
      ok) echo "115 456" > "$dir/watchdog.heartbeat" ;;
      restart) echo "115 789" > "$dir/watchdog.heartbeat" ;;
      down) touch "$dir/down" ;;
    esac
  fi
  return 0
}
for mode in ok stuck restart down; do
  n=0
  result=fail
  if verify_services "$dir" test "$dir/check"; then result=pass; fi
  if [[ "$mode" == ok ]]; then [[ "$result" == pass ]]; else [[ "$result" == fail ]]; fi
done
rm -f "$dir/down"
mode=ok n=0
if verify_services "$dir" wrong "$dir/check"; then exit 1; fi
echo "PASS deployment health checks"
