#!/bin/zsh
# 从已选择的本地手机取得镜头画面。父进程消失时关闭 scrcpy。
set -euo pipefail
DIR=${0:A:h}
source "$DIR/../lib/common.sh"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  print -r -- "用法: camera.sh <已选序列号> <front|back> <父进程 PID>"
  exit 0
fi
if (( $# != 3 )) || [[ "$2" != front && "$2" != back ]] || [[ "$3" != <-> ]]; then
  print -u2 -- "无法启动摄像头：参数无效。"
  exit 1
fi

expected_serial=$1
facing=$2
parent_pid=$3
"$DIR/connect.sh" >/dev/null
ADB=$(adb_bin)
SCRCPY=$(scrcpy_bin)
SERIAL=$(online_serial "$ADB")
if [[ "$SERIAL" != "$expected_serial" ]]; then
  print -u2 -- "所选手机的本地连接已变化，请重新连接后启动摄像头。"
  exit 1
fi
model=$("$ADB" -s "$SERIAL" shell getprop ro.product.model | tr -d '\r')
if [[ "$model" != PGT-AN20 && "$model" != PGT_AN20 ]]; then
  print -u2 -- "这款手机的摄像头尚未验证。"
  exit 1
fi
master=$("$ADB" -s "$SERIAL" shell settings get global phonestation_enabled | tr -d '\r')
if [[ "$master" == 0 ]]; then
  print -u2 -- "手机工位已暂停，请在手机上恢复后再启动摄像头。"
  exit 1
fi

python3 -c 'import os, signal, sys
for event in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP): signal.signal(event, signal.SIG_DFL)
os.execvp(sys.argv[1], sys.argv[1:])' "$SCRCPY" --serial="$SERIAL" --video-source=camera --camera-facing="$facing" \
  --no-audio --no-control --window-borderless --window-title='手机工位摄像头' --max-size=1280 &
camera_pid=$!
print -r -- "PHONE_CAMERA_PID=$camera_pid"
cleanup() {
  trap - EXIT INT TERM HUP
  kill -INT "$camera_pid" 2>/dev/null || true
  for attempt in {1..15}; do
    kill -0 "$camera_pid" 2>/dev/null || break
    sleep 0.2
  done
  if kill -0 "$camera_pid" 2>/dev/null; then
    kill -TERM "$camera_pid" 2>/dev/null || true
  fi
  for attempt in {1..10}; do
    kill -0 "$camera_pid" 2>/dev/null || break
    sleep 0.2
  done
  if kill -0 "$camera_pid" 2>/dev/null; then
    kill -KILL "$camera_pid" 2>/dev/null || true
  fi
  wait "$camera_pid" 2>/dev/null || true
}
trap cleanup EXIT INT TERM HUP

while kill -0 "$camera_pid" 2>/dev/null; do
  if ! kill -0 "$parent_pid" 2>/dev/null; then
    exit 0
  fi
  master=$("$ADB" -s "$SERIAL" shell settings get global phonestation_enabled 2>/dev/null | tr -d '\r') || {
    print -u2 -- "手机连接中断，摄像头已停止。"
    exit 1
  }
  if [[ "$master" == 0 ]]; then
    print -u2 -- "手机工位已暂停，摄像头已停止。"
    exit 1
  fi
  sleep 2
done
wait "$camera_pid"
