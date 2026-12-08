#!/bin/zsh
set -euo pipefail
DIR=${0:A:h}
source "$DIR/../lib/common.sh"

if [[ "${1:-}" == -h || "${1:-}" == --help ]]; then
  print -r -- "用法: sudo ./scripts/uninstall-microphone-driver.sh"
  print -r -- "移除手机工位麦克风组件。重启 Mac 后系统会移除这个音频输入设备。"
  exit 0
fi
if (( $# != 0 || EUID != 0 )); then
  print -u2 -- "用法: sudo ./scripts/uninstall-microphone-driver.sh"
  exit 1
fi
driver=/Library/Audio/Plug-Ins/HAL/PhoneStationMicrophone.driver
identifier=com.qx0657.phonestation.microphone.driver
if [[ ! -e "$driver" && ! -L "$driver" ]]; then
  print -r -- "手机工位麦克风组件未安装。"
  exit 0
fi
bundle_id=$(plutil -extract CFBundleIdentifier raw "$driver/Contents/Info.plist" 2>/dev/null || true)
if [[ -L "$driver" || ! -d "$driver" || "$bundle_id" != "$identifier" ]]; then
  print -u2 -- "驱动路径与手机工位组件身份不符。"
  exit 1
fi
rm -rf "$driver"
if pkgutil --pkg-info "$identifier" >/dev/null 2>&1; then
  pkgutil --forget "$identifier" >/dev/null
fi
print -r -- "已移除手机工位麦克风组件。请重启 Mac。"
