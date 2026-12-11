#!/bin/zsh
# 重新打包、归档旧包、替换安装并重启 Mac 手机工位应用。
set -euo pipefail
DIR=${0:A:h}
source "$DIR/../lib/common.sh"

if [[ ${1:-} == -h || ${1:-} == --help ]]; then
  print -r -- "用法: install-mac-app.sh [--skip-build] [--no-launch] [--target <应用路径>] [--source <源包路径>] [--archive-dir <归档目录>]"
  print -r -- "按顺序执行：重新构建 Mac 应用（可跳过）→ 退出目标旧包及随包网关 → 校验归档旧包 → 复制新包并核对签名与摘要 → 重新启动。"
  print -r -- "默认安装到 /Applications/手机工位.app，旧包归档到 ~/Library/Application Support/Phone Station/Backups。"
  exit 0
fi

exec python3 "$DIR/../lib/install_mac_app.py" "$@"
