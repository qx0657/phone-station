#!/bin/zsh
# 用本目录的源码生成仓库 build/adb-keep.apk。
# 说明见 ../../docs/adb-keep.md
set -euo pipefail
here=${0:A:h}
repo=${here:h:h}
JAVA_HOME=${JAVA_HOME:-/opt/homebrew/opt/openjdk}
export JAVA_HOME
export PATH="$JAVA_HOME/bin:$PATH"

if [[ ! -x "$JAVA_HOME/bin/javac" ]]; then
  print -u2 -- "找不到 javac。JAVA_HOME=$JAVA_HOME"
  exit 1
fi

sdk=${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}
jar=$sdk/platforms/android-35/android.jar
if [[ ! -f $jar ]]; then
  print -u2 -- "找不到 $jar"
  print -u2 -- "先安装：android sdk install platforms/android-35 build-tools/35.0.0"
  exit 1
fi
bt=$(print -l "$sdk"/build-tools/*(/N) | sort | tail -n 1)
if [[ -z $bt || ! -x $bt/aapt2 ]]; then
  print -u2 -- "找不到 build-tools。先安装：android sdk install build-tools/35.0.0"
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

python3 "$here/test_signing_key.py"

websocket_jars=("${(@f)$(python3 "$here/websocket_deps.py")}")
websocket_cp=${(j.:.)websocket_jars}
zxing_jars=("${(@f)$(python3 "$here/zxing_deps.py")}")
zxing_cp=${(j.:.)zxing_jars}

print -r -- "检查打开时机…"
javac --release 17 -classpath "$websocket_cp" -d "$work/policy" \
  "$here/src/dev/phonestation/adbkeep/KeeperPolicy.java" \
  "$here/src/dev/phonestation/adbkeep/WirelessControl.java" \
  "$here/src/dev/phonestation/adbkeep/InstallRecovery.java" \
  "$here/src/dev/phonestation/adbkeep/KeeperCopy.java" \
  "$here/src/dev/phonestation/adbkeep/HostLink.java" \
  "$here/src/dev/phonestation/adbkeep/RelayRetry.java" \
  "$here/src/dev/phonestation/adbkeep/RelayConnection.java" \
  "$here/src/dev/phonestation/adbkeep/RemoteChannel.java" \
  "$here/src/dev/phonestation/adbkeep/RelayProfile.java" \
  "$here/src/dev/phonestation/adbkeep/FeaturePolicy.java" \
  "$here/src/dev/phonestation/adbkeep/RemotePolicy.java" \
  "$here/src/dev/phonestation/adbkeep/RemotePermissionInfo.java" \
  "$here/src/dev/phonestation/adbkeep/AlertNote.java" \
  "$here/src/dev/phonestation/adbkeep/AlertSoundPlan.java" \
  "$here/src/dev/phonestation/adbkeep/AlertSender.java" \
  "$here/src/dev/phonestation/adbkeep/PermissionCopy.java" \
  "$here/src/dev/phonestation/adbkeep/McpHelp.java" \
  "$here/src/dev/phonestation/adbkeep/McpStatus.java" \
  "$here/src/dev/phonestation/adbkeep/AboutCopy.java" \
  "$here/src/dev/phonestation/adbkeep/StationNote.java" \
  "$here/src/dev/phonestation/adbkeep/StationText.java" \
  "$here/src/dev/phonestation/adbkeep/UsageCounters.java" \
  "$here/src/dev/phonestation/adbkeep/HelperPins.java" \
  "$here/src/dev/phonestation/adbkeep/FilePolicy.java" \
  "$here/src/dev/phonestation/adbkeep/Json.java" \
  "$here/src/dev/phonestation/adbkeep/StationPlaces.java" \
  "$here/src/dev/phonestation/adbkeep/StayAwake.java" \
  "$here/src/dev/phonestation/adbkeep/FileTypes.java" \
  "$here/src/dev/phonestation/adbkeep/StationHost.java" \
  "$here/src/dev/phonestation/adbkeep/LocalEventWait.java" \
  "$here/src/dev/phonestation/adbkeep/link/LinkFrame.java" \
  "$here/src/dev/phonestation/adbkeep/link/LinkAuth.java" \
  "$here/src/dev/phonestation/adbkeep/link/LinkInvite.java" \
  "$here/src/dev/phonestation/adbkeep/link/LinkSafety.java" \
  "$here/src/dev/phonestation/adbkeep/link/LinkSeal.java" \
  "$here/src/dev/phonestation/adbkeep/link/LinkSealPolicy.java" \
  "$here/src/dev/phonestation/adbkeep/link/LinkSealSession.java" \
  "$here/src/dev/phonestation/adbkeep/link/LinkFlow.java" \
  "$here/src/dev/phonestation/adbkeep/link/LinkEngine.java" \
  "$here/src/dev/phonestation/adbkeep/link/LinkMux.java" \
  "$here/src/dev/phonestation/adbkeep/link/LinkReceipts.java" \
  "$here/src/dev/phonestation/adbkeep/link/LinkEvents.java" \
  "$here/src/dev/phonestation/adbkeep/link/LinkRoute.java" \
  "$here/src/dev/phonestation/adbkeep/link/LocalWire.java" \
  "$here/src/dev/phonestation/adbkeep/link/LocalLink.java" \
  "$here/src/dev/phonestation/adbkeep/link/DirectAddress.java" \
  "$here/src/dev/phonestation/adbkeep/link/RemoteLink.java" \
  "$here/src/dev/phonestation/adbkeep/ClipboardState.java" \
  "$here/src/dev/phonestation/adbkeep/ClipboardAvailability.java" \
  "$here/src/dev/phonestation/adbkeep/HealthStatus.java" \
  "$here/src/dev/phonestation/adbkeep/DeviceKeyReport.java" \
  "$here/src/dev/phonestation/adbkeep/NotificationSyncState.java" \
  "$here/src/dev/phonestation/adbkeep/MicrophoneLease.java" \
  "$here/src/dev/phonestation/adbkeep/ClipboardMethods.java" \
  "$here/src/dev/phonestation/adbkeep/ShellRequest.java" \
  "$here/src/dev/phonestation/adbkeep/OperationJobs.java" \
  "$here/src/dev/phonestation/adbkeep/TerminalJobs.java" \
  "$here/src/dev/phonestation/adbkeep/ShellRunner.java" \
  "$here/src/dev/phonestation/adbkeep/ScreenCapture.java" \
  "$here/src/dev/phonestation/adbkeep/ScreenPackets.java" \
  "$here/src/dev/phonestation/adbkeep/ScreenRoute.java" \
  "$here/src/dev/phonestation/adbkeep/ProjectionHandoff.java" \
  "$here/src/dev/phonestation/adbkeep/ProjectionSessions.java" \
  "$here/src/dev/phonestation/adbkeep/AppMic.java" \
  "$here/src/dev/phonestation/adbkeep/StorageScan.java" \
  "$here/src/dev/phonestation/adbkeep/StorageClean.java" \
  "$here/src/dev/phonestation/adbkeep/MediaLibrary.java" \
  "$here/src/dev/phonestation/adbkeep/AppCatalog.java" \
  "$here/src/dev/phonestation/adbkeep/ActivityLog.java" \
  "$here/src/dev/phonestation/adbkeep/CameraCatalog.java" \
  "$here/src/dev/phonestation/adbkeep/FileOps.java" \
  "$here/src/dev/phonestation/adbkeep/SharePaths.java" \
  "$here/src/dev/phonestation/adbkeep/McpProtocol.java" \
  "$here/src/dev/phonestation/adbkeep/McpCatalog.java" \
  "$here/src/dev/phonestation/adbkeep/LoopbackBoundary.java" \
  "$here/src/dev/phonestation/adbkeep/McpHttp.java" \
  "$here/src/dev/phonestation/adbkeep/LinkTools.java" \
  "$here/src/dev/phonestation/adbkeep/LinkGrants.java" \
  "$here/src/dev/phonestation/adbkeep/LinkPairing.java" \
  "$here/src/dev/phonestation/adbkeep/LinkPairDesk.java" \
  "$here/src/dev/phonestation/adbkeep/LinkSealStore.java" \
  "$here/src/dev/phonestation/adbkeep/LinkPort.java" \
  "$here/src/dev/phonestation/adbkeep/LinkLiveEvents.java" \
  "$here/src/dev/phonestation/adbkeep/InstallPath.java" \
  "$here/src/dev/phonestation/adbkeep/LinkSnapshots.java" \
  "$here/src/dev/phonestation/adbkeep/LinkRemote.java" \
  "$here/test/KeeperPolicyTest.java" \
  "$here/test/WirelessControlTest.java" \
  "$here/test/InstallRecoveryTest.java" \
  "$here/test/KeeperCopyTest.java" \
  "$here/test/HostLinkTest.java" \
  "$here/test/RelayRetryTest.java" \
  "$here/test/RelayConnectionTest.java" \
  "$here/test/RemoteChannelTest.java" \
  "$here/test/EventLeaseTest.java" \
  "$here/test/RelayProfileTest.java" \
  "$here/test/RemotePolicyTest.java" \
  "$here/test/FeaturePolicyTest.java" \
  "$here/test/AlertNoteTest.java" \
  "$here/test/AlertSoundPlanTest.java" \
  "$here/test/AlertSenderTest.java" \
  "$here/test/PermissionCopyTest.java" \
  "$here/test/McpHelpTest.java" \
  "$here/test/McpStatusTest.java" \
  "$here/test/AboutCopyTest.java" \
  "$here/test/StationNoteTest.java" \
  "$here/test/StationTextTest.java" \
  "$here/test/UsageCountersTest.java" \
  "$here/test/HelperPinsTest.java" \
  "$here/test/LocalEventWaitTest.java" \
  "$here/test/LinkVectorTest.java" \
  "$here/test/LinkFlowTest.java" \
  "$here/test/LinkEngineTest.java" \
  "$here/test/LinkReceiptTest.java" \
  "$here/test/LocalLinkTest.java" \
  "$here/test/DirectAddressTest.java" \
  "$here/test/RemoteLinkTest.java" \
  "$here/test/CrossLinkTest.java" \
  "$here/test/LinkEventTest.java" \
  "$here/test/JsonTest.java" \
  "$here/test/FilePolicyTest.java" \
  "$here/test/FileOpsTest.java" \
  "$here/test/StorageScanTest.java" \
  "$here/test/MediaLibraryTest.java" \
  "$here/test/AppCatalogTest.java" \
  "$here/test/ActivityLogTest.java" \
  "$here/test/CameraCatalogTest.java" \
  "$here/test/StayAwakeTest.java" \
  "$here/test/ScreenCaptureTest.java" \
  "$here/test/ScreenRouteTest.java" \
  "$here/test/AppMicTest.java" \
  "$here/test/McpProtocolTest.java" \
  "$here/test/McpHttpTest.java" \
  "$here/test/LinkHttpTest.java" \
  "$here/test/WebSocketServerCostTest.java" \
  "$here/test/McpLoopbackTest.java" \
  "$here/test/OperationJobsTest.java" \
  "$here/test/TerminalJobsTest.java" \
  "$here/test/ShellRunnerTest.java" \
  "$here/test/ClipboardStateTest.java" \
  "$here/test/HealthStatusTest.java" \
  "$here/test/DeviceKeyReportTest.java" \
  "$here/test/NotificationSyncStateTest.java" \
  "$here/test/MicrophoneLeaseTest.java"
java -cp "$work/policy" dev.phonestation.adbkeep.KeeperPolicyTest
java -cp "$work/policy" dev.phonestation.adbkeep.WirelessControlTest
java -cp "$work/policy" dev.phonestation.adbkeep.InstallRecoveryTest
java -cp "$work/policy" dev.phonestation.adbkeep.KeeperCopyTest
java -cp "$work/policy" dev.phonestation.adbkeep.HostLinkTest
java -cp "$work/policy" dev.phonestation.adbkeep.RelayRetryTest
java -cp "$work/policy" dev.phonestation.adbkeep.RelayConnectionTest
java -cp "$work/policy" dev.phonestation.adbkeep.RemoteChannelTest
java -cp "$work/policy" dev.phonestation.adbkeep.EventLeaseTest
java -cp "$work/policy" dev.phonestation.adbkeep.RelayProfileTest
java -cp "$work/policy" dev.phonestation.adbkeep.RemotePolicyTest
java -cp "$work/policy" dev.phonestation.adbkeep.FeaturePolicyTest
java -cp "$work/policy" dev.phonestation.adbkeep.AlertNoteTest
java -cp "$work/policy" dev.phonestation.adbkeep.AlertSoundPlanTest
java -cp "$work/policy" dev.phonestation.adbkeep.AlertSenderTest
java -cp "$work/policy" dev.phonestation.adbkeep.PermissionCopyTest
java -cp "$work/policy" dev.phonestation.adbkeep.McpHelpTest
java -cp "$work/policy" dev.phonestation.adbkeep.McpStatusTest
java -cp "$work/policy" dev.phonestation.adbkeep.AboutCopyTest
java -cp "$work/policy" dev.phonestation.adbkeep.StationNoteTest
(cd "$repo" && java -cp "$work/policy" dev.phonestation.adbkeep.StationTextTest)
(cd "$repo" && java -cp "$work/policy" dev.phonestation.adbkeep.UsageCountersTest)
java -cp "$work/policy" dev.phonestation.adbkeep.HelperPinsTest
java -cp "$work/policy" dev.phonestation.adbkeep.LocalEventWaitTest
java -cp "$work/policy" dev.phonestation.adbkeep.LinkVectorTest
java -cp "$work/policy" dev.phonestation.adbkeep.LinkFlowTest
java -cp "$work/policy" dev.phonestation.adbkeep.LinkEngineTest
java -cp "$work/policy" dev.phonestation.adbkeep.LinkReceiptTest
java -cp "$work/policy" dev.phonestation.adbkeep.LocalLinkTest
java -cp "$work/policy" dev.phonestation.adbkeep.DirectAddressTest
(cd "$repo" && java -cp "$work/policy" dev.phonestation.adbkeep.RemoteLinkTest)
(cd "$repo" && java -cp "$work/policy" dev.phonestation.adbkeep.CrossLinkTest)
java -cp "$work/policy" dev.phonestation.adbkeep.LinkEventTest
java -cp "$work/policy" dev.phonestation.adbkeep.JsonTest
java -cp "$work/policy" dev.phonestation.adbkeep.FilePolicyTest
java -cp "$work/policy" dev.phonestation.adbkeep.FileOpsTest
java -cp "$work/policy" dev.phonestation.adbkeep.StorageScanTest
java -cp "$work/policy" dev.phonestation.adbkeep.MediaLibraryTest
java -cp "$work/policy" dev.phonestation.adbkeep.AppCatalogTest
java -cp "$work/policy" dev.phonestation.adbkeep.ActivityLogTest
java -cp "$work/policy" dev.phonestation.adbkeep.CameraCatalogTest
java -cp "$work/policy" dev.phonestation.adbkeep.StayAwakeTest
java -cp "$work/policy" dev.phonestation.adbkeep.ScreenCaptureTest
java -cp "$work/policy" dev.phonestation.adbkeep.ScreenRouteTest
java -cp "$work/policy" dev.phonestation.adbkeep.AppMicTest
java -cp "$work/policy" dev.phonestation.adbkeep.McpProtocolTest
java -cp "$work/policy" dev.phonestation.adbkeep.McpHttpTest
java -cp "$work/policy" dev.phonestation.adbkeep.LinkHttpTest
java -cp "$work/policy:$websocket_cp" dev.phonestation.adbkeep.WebSocketServerCostTest
java -cp "$work/policy" dev.phonestation.adbkeep.McpLoopbackTest
java -cp "$work/policy" dev.phonestation.adbkeep.OperationJobsTest
java -cp "$work/policy" dev.phonestation.adbkeep.TerminalJobsTest
java -cp "$work/policy" dev.phonestation.adbkeep.ShellRunnerTest
java -cp "$work/policy" dev.phonestation.adbkeep.ClipboardStateTest
java -cp "$work/policy" dev.phonestation.adbkeep.HealthStatusTest
java -cp "$work/policy" dev.phonestation.adbkeep.DeviceKeyReportTest
java -cp "$work/policy" dev.phonestation.adbkeep.NotificationSyncStateTest
java -cp "$work/policy" dev.phonestation.adbkeep.MicrophoneLeaseTest

print -r -- "打包资源…"
"$bt/aapt2" compile --dir "$here/res" -o "$work/compiled.zip"
mkdir -p "$work/flats"
unzip -q "$work/compiled.zip" -d "$work/flats"
flats=("${(@f)$(find "$work/flats" -name '*.flat')}")
"$bt/aapt2" link \
  -I "$jar" \
  --manifest "$here/AndroidManifest.xml" \
  --java "$work/gen" \
  --min-sdk-version 29 \
  --target-sdk-version 35 \
  --compile-sdk-version-code 35 \
  --compile-sdk-version-name 35 \
  -o "$work/unsigned.apk" \
  "${flats[@]}"

print -r -- "取 Shizuku API…"
shizuku_dir=$repo/build/third_party/shizuku
shizuku_ver=13.1.5
shizuku_base=https://repo1.maven.org/maven2/dev/rikka/shizuku
mkdir -p "$shizuku_dir"
shizuku_jars=()
for artifact in api aidl shared provider; do
  aar=$shizuku_dir/${artifact}-${shizuku_ver}.aar
  classes=$shizuku_dir/${artifact}-${shizuku_ver}.jar
  if [[ ! -f $aar ]]; then
    curl -fsSL -o "$aar" "$shizuku_base/$artifact/$shizuku_ver/${artifact}-${shizuku_ver}.aar"
  fi
  if [[ ! -f $classes || $aar -nt $classes ]]; then
    unzip -p "$aar" classes.jar > "$classes"
  fi
  shizuku_jars+=("$classes")
done
shizuku_cp=${(j.:.)shizuku_jars}

print -r -- "编译…"
javac --release 17 -classpath "$jar:$shizuku_cp:$websocket_cp:$zxing_cp" -d "$work/classes" \
  "$work/gen/dev/phonestation/adbkeep/R.java" \
  "$here"/src/dev/phonestation/adbkeep/*.java \
  "$here"/src/dev/phonestation/adbkeep/link/*.java
mkdir -p "$work/dex"
class_files=("${(@f)$(find "$work/classes" -name '*.class')}")
"$bt/d8" --min-api 29 --lib "$jar" --output "$work/dex" "${class_files[@]}" "${shizuku_jars[@]}" "${websocket_jars[@]}" "${zxing_jars[@]}"
zip -j -q "$work/unsigned.apk" "$work/dex/classes.dex"
mkdir -p "$work/META-INF/services"
unzip -p "$repo/build/third_party/websocket/slf4j-nop-2.0.13.jar" META-INF/services/org.slf4j.spi.SLF4JServiceProvider > "$work/META-INF/services/org.slf4j.spi.SLF4JServiceProvider"
(cd "$work" && zip -q unsigned.apk META-INF/services/org.slf4j.spi.SLF4JServiceProvider)

print -r -- "构建 Android PTY…"
go -C "$here/terminal" test -race ./...
mkdir -p "$work/assets"
cp "$repo/app/i18n/en.json" "$work/assets/ui-en.json"
GOOS=android GOARCH=arm64 CGO_ENABLED=0 go -C "$here/terminal" build -trimpath -ldflags='-s -w' -o "$work/assets/terminal-arm64" .
(cd "$work" && zip -q unsigned.apk assets/terminal-arm64 assets/ui-en.json)

print -r -- "构建远程视频桥…"
go -C "$here/screen" test -race ./...
GOOS=android GOARCH=arm64 CGO_ENABLED=0 go -C "$here/screen" build -trimpath -ldflags='-s -w' -o "$work/assets/screen-arm64" .
screen_server=$repo/build/third_party/scrcpy/scrcpy-server-4.1
screen_sha=deacb991ed2509715160ffdc7907e47b4160eb30d1566217e9047fd5b8850cae
mkdir -p "${screen_server:h}"
if [[ ! -f "$screen_server" ]]; then
  curl -fsSL https://github.com/Genymobile/scrcpy/releases/download/v4.1/scrcpy-server-v4.1 -o "$screen_server.tmp"
  mv "$screen_server.tmp" "$screen_server"
fi
if [[ $(shasum -a 256 "$screen_server" | cut -d ' ' -f 1) != "$screen_sha" ]]; then
  print -u2 -- "scrcpy-server 4.1 摘要不匹配"; exit 1
fi
cp "$screen_server" "$work/assets/scrcpy-server"
cp "$repo/docs/licenses/scrcpy.txt" "$work/assets/scrcpy-license.txt"
cp "$repo/docs/licenses/coder-websocket.txt" "$work/assets/coder-websocket-license.txt"
cp "$repo/docs/licenses/java-websocket.txt" "$work/assets/java-websocket-license.txt"
cp "$repo/docs/licenses/slf4j.txt" "$work/assets/slf4j-license.txt"
cp "$repo/docs/licenses/zxing.txt" "$work/assets/zxing-license.txt"
(cd "$work" && zip -q unsigned.apk assets/screen-arm64 assets/scrcpy-server assets/scrcpy-license.txt assets/coder-websocket-license.txt assets/java-websocket-license.txt assets/slf4j-license.txt assets/zxing-license.txt)

mkdir -p "$repo/build"
# 签过名的钥匙不放进 build/。删掉构建目录或换一台电脑时，把这一份拷到同一路径再编，才不用卸掉重装。
ks_dir=${PHONE_STATION_KEY_DIR:-$HOME/.phonestation}
legacy=$repo/build/adb-keep.keystore
if ! signing_output=$(python3 "$here/signing_key.py" "$ks_dir" "$legacy"); then
  exit 1
fi
signing_paths=("${(@f)signing_output}")
ks=${signing_paths[1]}
ks_password=${signing_paths[2]}

out=$repo/build/adb-keep.apk
"$bt/zipalign" -f 4 "$work/unsigned.apk" "$work/aligned.apk"
"$bt/apksigner" sign \
  --ks "$ks" \
  --ks-key-alias adbkeep \
  --ks-pass "file:$ks_password" \
  --out "$out" \
  "$work/aligned.apk"
print -r -- "写入 $out"
