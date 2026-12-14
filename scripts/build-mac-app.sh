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
  print -u2 -- "找不到 Go。先安装 Go 1.23 或更新版本，再构建 Mac App。"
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

spawn_job run_swift_test "$ROOT/build/.phone-station/reconnect-policy-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/Reconnect.swift" "$ROOT/app/mac/ReconnectPolicyTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/adb-command-line-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/AdbCommandLine.swift" "$ROOT/app/mac/AdbCommandLineTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/remote-relay-profile-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/RemoteRelayProfile.swift" "$ROOT/app/mac/StationRunner.swift" \
  "$ROOT/app/mac/UsageCounters.swift" "$ROOT/app/mac/RemoteRelayProfileTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/remote-event-session-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/RemoteEventSession.swift" "$ROOT/app/mac/RemoteEventSessionTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/station-runner-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/StationRunner.swift" "$ROOT/app/mac/UsageCounters.swift" \
  "$ROOT/app/mac/StationRunnerTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/adb-device-stream-test" \
  "$ROOT/app/mac/AdbDeviceStream.swift" "$ROOT/app/mac/AdbDeviceStreamTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/camera-session-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/UsageCounters.swift" \
  "$ROOT/app/mac/StationRunner.swift" "$ROOT/app/mac/CameraSession.swift" "$ROOT/app/mac/CameraSessionTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/clipboard-sync-policy-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/OperationContract.swift" "$ROOT/app/mac/ClipboardProtocol.swift" "$ROOT/app/mac/ClipboardSyncPolicyTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/clipboard-session-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/OperationContract.swift" "$ROOT/app/mac/ClipboardProtocol.swift" "$ROOT/app/mac/ClipboardSession.swift" \
  "$ROOT/app/mac/UsageCounters.swift" "$ROOT/app/mac/ClipboardSessionTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/clipboard-transport-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/OperationContract.swift" "$ROOT/app/mac/ClipboardProtocol.swift" "$ROOT/app/mac/ClipboardSession.swift" \
  "$ROOT/app/mac/UsageCounters.swift" "$ROOT/app/mac/ClipboardTransportTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/device-health-session-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/OperationContract.swift" "$ROOT/app/mac/ClipboardProtocol.swift" "$ROOT/app/mac/DeviceHealthSession.swift" \
  "$ROOT/app/mac/DeviceHealthSessionTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/notification-session-test" \
  -framework UserNotifications "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/OperationContract.swift" "$ROOT/app/mac/ClipboardProtocol.swift" \
  "$ROOT/app/mac/NotificationProtocol.swift" "$ROOT/app/mac/NotificationDelivery.swift" \
  "$ROOT/app/mac/NotificationSession.swift" "$ROOT/app/mac/NotificationBanner.swift" "$ROOT/app/mac/NotificationSessionTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/notification-banner-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/NotificationProtocol.swift" \
  "$ROOT/app/mac/NotificationBanner.swift" "$ROOT/app/mac/NotificationBannerTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/install-task-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/InstallTask.swift" "$ROOT/app/mac/InstallTaskTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/install-verdict-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/OperationContract.swift" \
  "$ROOT/app/mac/ClipboardProtocol.swift" "$ROOT/app/mac/InstallVerdict.swift" "$ROOT/app/mac/InstallVerdictTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/clean-protocol-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/OperationContract.swift" \
  "$ROOT/app/mac/ClipboardProtocol.swift" "$ROOT/app/mac/CleanProtocol.swift" \
  "$ROOT/app/mac/CleanSession.swift" "$ROOT/app/mac/CleanProtocolTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/install-coordinator-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/OperationContract.swift" \
  "$ROOT/app/mac/ClipboardProtocol.swift" "$ROOT/app/mac/FileShare.swift" \
  "$ROOT/app/mac/InstallVerdict.swift" "$ROOT/app/mac/InstallCoordinator.swift" \
  "$ROOT/app/mac/InstallCoordinatorTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/command-session-test" \
  -framework CoreServices \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/StationState.swift" "$ROOT/app/mac/StationRunner.swift" \
  "$ROOT/app/mac/UsageCounters.swift" "$ROOT/app/mac/OperationContract.swift" "$ROOT/app/mac/ClipboardProtocol.swift" "$ROOT/app/mac/AdbCommandLine.swift" \
  "$ROOT/app/mac/TerminalLaunch.swift" "$ROOT/app/mac/CommandSession.swift" "$ROOT/app/mac/CommandSessionTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/ai-provider-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/OperationContract.swift" "$ROOT/app/mac/ClipboardProtocol.swift" \
  "$ROOT/app/mac/AIProvider.swift" "$ROOT/app/mac/AppClassification.swift" "$ROOT/app/mac/AISuggestions.swift" \
  "$ROOT/app/mac/AppGroups.swift" "$ROOT/app/mac/AIProviderTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/localization-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/StationLocalizationTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/operation-envelope-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/OperationContract.swift" \
  "$ROOT/app/mac/ClipboardProtocol.swift" "$ROOT/app/mac/OperationEnvelopeTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/operation-contract-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/OperationContract.swift" \
  "$ROOT/app/mac/OperationLedger.swift" "$ROOT/app/mac/PhoneRoster.swift" \
  "$ROOT/app/mac/OperationContractTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/pairing-prompt-test" \
  "$ROOT/app/mac/PairingPrompt.swift" "$ROOT/app/mac/PairingPromptTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/file-delivery-test" \
  -framework AppKit -framework ImageIO \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/OperationContract.swift" \
  "$ROOT/app/mac/FileShare.swift" "$ROOT/app/mac/FileTransfer.swift" \
  "$ROOT/app/mac/FileDelivery.swift" "$ROOT/app/mac/FileDeliveryTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/inbox-snapshot-test" \
  "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/OperationContract.swift" \
  "$ROOT/app/mac/InboxSnapshot.swift" "$ROOT/app/mac/InboxSnapshotTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/usage-counters-test" \
  "$ROOT/app/mac/OperationContract.swift" "$ROOT/app/mac/ClipboardProtocol.swift" "$ROOT/app/mac/UsageCounters.swift" "$ROOT/app/mac/UsageCountersTest.swift"
spawn_job run_swift_test "$ROOT/build/.phone-station/microphone-phone-test" \
  -framework CryptoKit "$ROOT/app/mac/StationLocalization.swift" "$ROOT/app/mac/OperationContract.swift" "$ROOT/app/mac/ClipboardProtocol.swift" \
  "$ROOT/app/mac/UsageCounters.swift" "$ROOT/app/mac/StationRunner.swift" "$ROOT/app/mac/PhoneRoster.swift" \
  "$ROOT/app/mac/AdbDeviceStream.swift" "$ROOT/app/mac/MicrophonePhone.swift" "$ROOT/app/mac/MicrophonePhoneTest.swift"

# Compile MicrophoneSessionTest in Wave 1 and run it alongside ConnectionStatusTest on quiet CPU.
spawn_job "$SWIFTC" -parse-as-library -swift-version 5 "$ROOT/app/mac/StationLocalization.swift" -target "$TARGET" -sdk "$SDK" \
  -framework AppKit -framework CoreAudio -framework CryptoKit \
  "$ROOT/app/mac/OperationContract.swift" "$ROOT/app/mac/ClipboardProtocol.swift" "$ROOT/app/mac/UsageCounters.swift" "$ROOT/app/mac/StationRunner.swift" \
  "$ROOT/app/mac/PhoneRoster.swift" "$ROOT/app/mac/AdbDeviceStream.swift" "$ROOT/app/mac/MicrophonePhone.swift" \
  "$ROOT/app/mac/MicrophoneAudio.swift" "$ROOT/app/mac/MicrophoneSession.swift" \
  "$ROOT/app/mac/MicrophoneSessionTest.swift" \
  -o "$ROOT/build/.phone-station/microphone-session-test"

wait_all_jobs

# Wave 2: run timing-sensitive Mac tests after heavy compilations finish.
spawn_job "$ROOT/build/.phone-station/microphone-session-test"
spawn_job "$CONNECTION_TEST"
wait_all_jobs

cp "$ROOT/app/mac/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/app/i18n/en.json" "$CONTENTS/Resources/ui-en.json"
cp -R "$ROOT/app/mac/en.lproj" "$ROOT/app/mac/zh-Hans.lproj" "$CONTENTS/Resources/"
cp "$ROOT/README.md" "$RESOURCES/README.md"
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
print -r -- "已生成 $APP"
