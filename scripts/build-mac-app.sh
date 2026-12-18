#!/bin/zsh
# 在本机生成可直接打开的 Mac 菜单栏应用。
set -euo pipefail
DIR=${0:A:h}
source "$DIR/../lib/common.sh"
ROOT=${DIR:h}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  print -r -- "用法: build-mac-app.sh"
  print -r -- "生成 build/.phone-station/手机工位.app；可复制到 /Applications 使用。"
  exit 0
fi
if (( $# > 0 )); then
  print -u2 -- "用法: build-mac-app.sh"
  exit 1
fi

SWIFTC=$(xcrun --find swiftc)
SDK=$(xcrun --show-sdk-path)
sdk_version=$(xcrun --show-sdk-version)
if (( ${sdk_version%%.*} < 26 )); then
  print -u2 -- "Mac App 构建需要 macOS 26 或更新 SDK；请用 DEVELOPER_DIR 选择兼容的 Xcode/Command Line Tools。"
  exit 1
fi
TARGET="$(uname -m)-apple-macosx14.0"
mkdir -p "$ROOT/build/.phone-station"
GO=$(command -v go || true)
if [[ -z $GO ]]; then
  print -u2 -- "找不到 Go。先安装 Go 1.24 或更新版本，再构建 Mac App。"
  exit 1
fi

BUILD_JOBS=$(sysctl -n hw.ncpu 2>/dev/null || echo 4)
(( BUILD_JOBS < 1 )) && BUILD_JOBS=4
PARALLEL_JOBS=$BUILD_JOBS
(( PARALLEL_JOBS > 8 )) && PARALLEL_JOBS=8
FULL_SWIFT_JOBS=$(( BUILD_JOBS > 2 ? BUILD_JOBS / 2 : 1 ))

APP="$ROOT/build/.phone-station/手机工位.app"
STAGING="$ROOT/build/.phone-station/.build-$$.app"
CONTENTS="$STAGING/Contents"
RESOURCES="$CONTENTS/Resources/phone-station"
ICON_WORK="$ROOT/build/.phone-station/icon-work"
ICONSET="$ICON_WORK/AppIcon.iconset"
typeset -a JOB_PIDS=()

cleanup() {
  local pid
  for pid in "${JOB_PIDS[@]}"; do
    kill "$pid" 2>/dev/null || true
  done
  rm -rf "$STAGING"
}
trap cleanup EXIT INT TERM

spawn_job() {
  "$@" &
  JOB_PIDS+=($!)
  if (( ${#JOB_PIDS[@]} >= PARALLEL_JOBS )); then
    local oldest=${JOB_PIDS[1]}
    shift 1 JOB_PIDS
    wait "$oldest"
  fi
}

wait_all_jobs() {
  local pid rc=0
  for pid in "${JOB_PIDS[@]}"; do
    wait "$pid" || rc=$?
  done
  JOB_PIDS=()
  return $rc
}

run_swift_test() {
  local out=$1
  shift
  "$SWIFTC" -parse-as-library -swift-version 5 -target "$TARGET" -sdk "$SDK" "$@" -o "$out"
  (cd "$ROOT" && "$out")
}

build_gateway_and_pair_test() {
  "$GO" -C "$ROOT/lib/remote-gateway" build -trimpath \
    -o "$ROOT/build/.phone-station/.phone-relay-gateway-$$" .
  mv -f "$ROOT/build/.phone-station/.phone-relay-gateway-$$" "$ROOT/build/.phone-station/phone-relay-gateway"
  python3 "$ROOT/lib/test_mcp_pair.py"
}

build_station_bin() {
  "$GO" -C "$ROOT/lib/stationd" build -trimpath \
    -o "$ROOT/build/.phone-station/.station-$$" ./cmd/stationd
  mv -f "$ROOT/build/.phone-station/.station-$$" "$ROOT/build/.phone-station/station"
}

build_microphone_driver_test() {
  xcrun clang -std=c11 -O2 -Wall -Wextra -Werror -Wno-unused-parameter \
    -framework CoreFoundation -framework CoreAudio \
    "$ROOT/app/mac/microphone/Driver.c" "$ROOT/app/mac/microphone/PCMBuffer.c" \
    "$ROOT/app/mac/microphone/DriverTest.c" \
    -o "$ROOT/build/.phone-station/microphone-driver-test"
  "$ROOT/build/.phone-station/microphone-driver-test"
}

build_icon() {
  mkdir -p "$ICONSET"
  "$SWIFTC" -O -target "$(uname -m)-apple-macosx14.0" -sdk "$SDK" \
    -framework AppKit "$ROOT/app/mac/MakeIcon.swift" -o "$ICON_WORK/make-icon"
  "$ICON_WORK/make-icon" "$ICON_WORK/icon-1024.png"
  local size double
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$ICON_WORK/icon-1024.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$ICON_WORK/icon-1024.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$CONTENTS/Resources/AppIcon.icns"
}

mkdir -p "$CONTENTS/MacOS" "$RESOURCES/scripts" "$RESOURCES/lib" "$RESOURCES/licenses" \
  "$RESOURCES/lib/microphone" "$RESOURCES/lib/torch-audio" "$CONTENTS/Library/LaunchAgents"

sources=()
for file in "$ROOT"/app/mac/*.swift; do
  name=${file:t}
  if [[ $name == *Test.swift || $name == MakeIcon.swift ]]; then
    continue
  fi
  sources+=("$file")
done
CONNECTION_TEST="$ROOT/build/.phone-station/connection-status-test"
test_sources=()
for file in "${sources[@]}"; do
  [[ ${file:t} == PhoneStationApp.swift ]] || test_sources+=("$file")
done

# Wave 1: independent Go/Python/C/Android/Swift builds and non-timing-sensitive tests in parallel.
spawn_job "$SWIFTC" -parse-as-library -swift-version 5 -j "$FULL_SWIFT_JOBS" \
  -target "$TARGET" -sdk "$SDK" \
  -framework SwiftUI -framework AppKit -framework CoreServices -framework ServiceManagement -framework QuartzCore \
  -framework AVFoundation -framework ImageIO -framework UserNotifications -framework CoreAudio \
  "${test_sources[@]}" "$ROOT/app/mac/ConnectionStatusTest.swift" \
  -o "$CONNECTION_TEST"

spawn_job "$SWIFTC" -parse-as-library -swift-version 5 -O -j "$FULL_SWIFT_JOBS" \
  -target "$TARGET" -sdk "$SDK" \
  -framework SwiftUI -framework AppKit -framework CoreServices -framework ServiceManagement -framework QuartzCore \
  -framework AVFoundation -framework ImageIO -framework UserNotifications -framework CoreAudio \
  "${sources[@]}" \
  -o "$CONTENTS/MacOS/PhoneStation"

spawn_job "$ROOT/lib/android/build.sh"
spawn_job "$ROOT/lib/android/microphone/build.sh"
spawn_job "$ROOT/scripts/build-microphone-driver.sh"

spawn_job "$GO" -C "$ROOT/lib/remote-gateway" test -race ./...
spawn_job build_gateway_and_pair_test
spawn_job build_station_bin
spawn_job python3 "$ROOT/lib/test_mcp_stop.py"
spawn_job python3 "$ROOT/lib/test_notify_mcp.py"
spawn_job python3 "$ROOT/lib/test_remote_ops.py"
spawn_job python3 "$ROOT/lib/build_keychain.py" --compiler "$SWIFTC" --target "$TARGET" --sdk "$SDK" \
  --source "$ROOT/lib/remote-gateway/keychain/main.swift" \
  --binary "$ROOT/build/.phone-station/phone-relay-keychain"
spawn_job "$SWIFTC" -O -swift-version 5 \
  -target "$TARGET" -sdk "$SDK" -framework Security -framework CryptoKit \
  -o "$ROOT/build/.phone-station/phone-device-key" \
  "$ROOT/app/mac/DeviceKey.swift" \
  "$ROOT/lib/remote-gateway/devicekey/main.swift"
spawn_job build_microphone_driver_test
spawn_job build_icon

# Independent Swift tests come from lib/check.py. ConnectionStatusTest stays on the full source list above.
typeset -a SWIFT_TEST_FRAMEWORKS=(
  -framework AppKit -framework ImageIO -framework CoreServices -framework CoreAudio
  -framework UserNotifications -framework Security -framework CryptoKit
)
typeset -a QUIET_TESTS=()
INVENTORY="$ROOT/build/.phone-station/mac-test-inventory.txt"
python3 "$ROOT/lib/check.py" --inventory > "$INVENTORY"
while IFS=$'\t' read -r slug kind files_text; do
  [[ -n $slug ]] || continue
  out="$ROOT/build/.phone-station/${slug}-test"
  files=(${=files_text})
  abs=()
  for name in "${files[@]}"; do
    abs+=("$ROOT/app/mac/$name")
  done
  if [[ $kind == quiet ]]; then
    spawn_job "$SWIFTC" -parse-as-library -swift-version 5 -target "$TARGET" -sdk "$SDK" \
      "${SWIFT_TEST_FRAMEWORKS[@]}" "${abs[@]}" -o "$out"
    QUIET_TESTS+=("$out")
  else
    spawn_job run_swift_test "$out" "${SWIFT_TEST_FRAMEWORKS[@]}" "${abs[@]}"
  fi
done < "$INVENTORY"
rm -f "$INVENTORY"

wait_all_jobs

# Wave 2: run timing-sensitive Mac tests after heavy compilations finish.
for bin in "${QUIET_TESTS[@]}"; do
  spawn_job "$bin"
done
spawn_job "$CONNECTION_TEST"
wait_all_jobs

cp "$ROOT/app/mac/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/app/i18n/en.json" "$CONTENTS/Resources/ui-en.json"
cp -R "$ROOT/app/mac/en.lproj" "$ROOT/app/mac/zh-Hans.lproj" "$CONTENTS/Resources/"
mkdir -p "$RESOURCES/docs/assets"
cp "$ROOT/LICENSE" "$RESOURCES/"
cp "$ROOT/docs/assets/phone-station.svg" "$RESOURCES/docs/assets/"
# 首页和手册离线可读，未随包分发的技术文档在仓库中打开。
python3 - "$ROOT" "$RESOURCES" <<'PY'
from pathlib import Path
import re, sys

root, bundle = map(Path, sys.argv[1:])
guides = (Path("README.md"), Path("docs/usage.md"))
for guide in guides:
    def link(match):
        target = (root / guide.parent / match[1]).resolve().relative_to(root)
        if target in guides:
            return match[0]
        return f"](https://github.com/qx0657/phone-station/blob/main/{target}"

    text = (root / guide).read_text(encoding="utf-8")
    text = re.sub(r"\]\(([\w./-]+\.md)(?=[#)])", link, text)
    (bundle / guide).write_text(text, encoding="utf-8")
PY
cp "$ROOT/docs/licenses/"*.txt "$RESOURCES/licenses/"
for name in connect.sh disconnect.sh status.sh mirror.sh camera.sh record.sh screenshot.sh stay-awake.sh torch.sh mcp.sh pair-code.sh android.sh notify.sh shell.sh terminal.sh install-apk.sh uninstall-microphone-driver.sh; do
  cp "$ROOT/scripts/$name" "$RESOURCES/scripts/$name"
done
cp "$ROOT/build/phone-app.apk" "$RESOURCES/phone-app.apk"
cp "$ROOT/build/.phone-station/PhoneStationMicrophone.pkg" "$RESOURCES/"
cp "$ROOT/build/.phone-station/mic-agent.dex" "$RESOURCES/lib/microphone/mic-agent.dex"
cp "$ROOT/lib/common.sh" "$ROOT/lib/adb_mdns.py" "$ROOT/lib/torch.dex" "$ROOT/lib/torch_beat.py" "$RESOURCES/lib/"
mkdir -p "$RESOURCES/lib/obs"
cp "$ROOT/lib/obs/camera.lua" "$RESOURCES/lib/obs/camera.lua"
cp "$ROOT/lib/notify_mcp.py" "$ROOT/lib/remote_ops.py" "$ROOT/lib/remote_terminal.py" "$ROOT/lib/pair_qr.py" "$ROOT/lib/notify-sound.dex" "$RESOURCES/lib/"
cp "$ROOT/build/.phone-station/phone-relay-gateway" "$RESOURCES/lib/phone-relay-gateway"
cp "$ROOT/build/.phone-station/phone-relay-keychain" "$RESOURCES/lib/phone-relay-keychain"
cp "$ROOT/build/.phone-station/phone-device-key" "$RESOURCES/lib/phone-device-key"
cp "$ROOT/build/.phone-station/station" "$RESOURCES/lib/station"
if [[ -f "$ROOT/build/third_party/scrcpy/scrcpy-server-4.1" ]]; then
  cp "$ROOT/build/third_party/scrcpy/scrcpy-server-4.1" "$RESOURCES/lib/scrcpy-server-4.1"
fi
chmod +x "$RESOURCES/lib/phone-relay-gateway" "$RESOURCES/lib/phone-relay-keychain" "$RESOURCES/lib/phone-device-key" "$RESOURCES/lib/station"
cp "$ROOT/lib/torch-audio/main.swift" "$RESOURCES/lib/torch-audio/"
audio_src="$ROOT/lib/torch-audio/main.swift"
audio_bin="$ROOT/lib/torch-audio/torch-audio"
if [[ -x "$audio_bin" && ! "$audio_src" -nt "$audio_bin" ]]; then
  cp "$audio_bin" "$RESOURCES/lib/torch-audio/torch-audio"
else
  # Process tap 从 14.2 才有。App 目标是 14.0，沿用它时 swiftc 会直接拒绝这些调用。
  "$SWIFTC" -O -framework CoreAudio -framework AudioToolbox \
    -target "$(uname -m)-apple-macosx14.2" -sdk "$SDK" \
    -o "$RESOURCES/lib/torch-audio/torch-audio" "$audio_src"
fi
chmod +x "$RESOURCES/lib/torch-audio/torch-audio"

"$GO" -C "$ROOT/lib/stationd" run ./cmd/stationd plist-bundle > "$CONTENTS/Library/LaunchAgents/dev.phonestation.stationd.plist"
plutil -lint "$CONTENTS/Info.plist"
plutil -lint "$CONTENTS/Library/LaunchAgents/dev.phonestation.stationd.plist"
codesign --force --deep --sign - "$STAGING"
rm -rf "$APP"
mv "$STAGING" "$APP"
python3 "$ROOT/lib/release_manifest.py" android "$ROOT/build/phone-app.apk" "$ROOT/build/.phone-station/android-manifest.json"
python3 "$ROOT/lib/release_manifest.py" mac "$APP" "$ROOT/build/.phone-station/mac-manifest.json"
python3 "$ROOT/lib/release_manifest.py" --verify "$ROOT/build/.phone-station/android-manifest.json" "$ROOT/build/phone-app.apk"
python3 "$ROOT/lib/release_manifest.py" --verify "$ROOT/build/.phone-station/mac-manifest.json" "$APP"
print -r -- "已生成 $APP"
