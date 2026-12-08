#!/bin/zsh
set -euo pipefail
DIR=${0:A:h}
source "$DIR/../lib/common.sh"

if [[ "${1:-}" == -h || "${1:-}" == --help ]]; then
  print -r -- "用法: build-microphone-driver.sh"
  print -r -- "生成 build/.phone-station/PhoneStationMicrophone.pkg。"
  exit 0
fi
if (( $# != 0 )); then
  print -u2 -- "用法: build-microphone-driver.sh"
  exit 1
fi

out="${DIR:h}/build/.phone-station"
src="${DIR:h}/app/mac/microphone"
mkdir -p "$out"
work=$(mktemp -d "$out/.microphone-build.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
driver="$work/root/PhoneStationMicrophone.driver/Contents"
mkdir -p "$driver/MacOS" "$driver/Resources"
cp "$src/Info.plist" "$driver/Info.plist"
cp -R "$src/en.lproj" "$src/zh-Hans.lproj" "$driver/Resources/"
plutil -lint "$driver/Info.plist"
xcrun clang -std=c11 -O2 -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 \
  -Wall -Wextra -Werror -Wno-unused-parameter -fvisibility=hidden -bundle \
  -framework CoreFoundation -framework CoreAudio \
  "$src/Driver.c" "$src/PCMBuffer.c" -o "$driver/MacOS/PhoneStationMicrophone"
codesign --force --sign - "${driver:h}"
codesign --verify --strict "${driver:h}"
version=$(plutil -extract CFBundleVersion raw "$driver/Info.plist")
pkgbuild --root "$work/root" --ownership recommended --install-location /Library/Audio/Plug-Ins/HAL \
  --identifier com.qx0657.phonestation.microphone.driver --version "$version" \
  "$work/PhoneStationMicrophone.pkg"
mv -f "$work/PhoneStationMicrophone.pkg" "$out/PhoneStationMicrophone.pkg"
print -r -- "已生成 $out/PhoneStationMicrophone.pkg"
