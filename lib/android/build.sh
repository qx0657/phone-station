#!/bin/zsh
# 用本目录的源码生成仓库 build/phone-app.apk。
# 说明见 ../../docs/android.md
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

python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import check; check.require_android_inventory()' "$repo/lib"

print -r -- "检查打开时机…"
javac --release 17 -classpath "$websocket_cp:$zxing_cp" -d "$work/policy" \
  "$here/src/dev/phonestation/KeeperPolicy.java" \
  "$here/src/dev/phonestation/WirelessBeacon.java" \
  "$here/src/dev/phonestation/WirelessControl.java" \
  "$here/src/dev/phonestation/InstallRecovery.java" \
  "$here/src/dev/phonestation/KeeperCopy.java" \
  "$here/src/dev/phonestation/HostLink.java" \
  "$here/src/dev/phonestation/RelayRetry.java" \
  "$here/src/dev/phonestation/RelayConnection.java" \
  "$here/src/dev/phonestation/RemoteChannel.java" \
  "$here/src/dev/phonestation/RelayProfile.java" \
  "$here/src/dev/phonestation/FeaturePolicy.java" \
  "$here/src/dev/phonestation/FindPhoneSession.java" \
  "$here/src/dev/phonestation/FindPhoneVolume.java" \
  "$here/src/dev/phonestation/RemotePolicy.java" \
  "$here/src/dev/phonestation/RemotePermissionInfo.java" \
  "$here/src/dev/phonestation/AlertNote.java" \
  "$here/src/dev/phonestation/AlertSoundPlan.java" \
  "$here/src/dev/phonestation/AlertSender.java" \
  "$here/src/dev/phonestation/PermissionCopy.java" \
  "$here/src/dev/phonestation/McpHelp.java" \
  "$here/src/dev/phonestation/McpStatus.java" \
  "$here/src/dev/phonestation/AboutCopy.java" \
  "$here/src/dev/phonestation/StationNote.java" \
  "$here/src/dev/phonestation/StationText.java" \
  "$here/src/dev/phonestation/UsageCounters.java" \
  "$here/src/dev/phonestation/HelperPins.java" \
  "$here/src/dev/phonestation/FilePolicy.java" \
  "$here/src/dev/phonestation/Json.java" \
  "$here/src/dev/phonestation/ActivityProjection.java" \
  "$here/src/dev/phonestation/OperationEnvelope.java" \
  "$here/src/dev/phonestation/GalleryContract.java" \
  "$here/src/dev/phonestation/GalleryIndex.java" \
  "$here/src/dev/phonestation/GallerySession.java" \
  "$here/src/dev/phonestation/GalleryWire.java" \
  "$here/src/dev/phonestation/StationPlaces.java" \
  "$here/src/dev/phonestation/StayAwake.java" \
  "$here/src/dev/phonestation/FileTypes.java" \
  "$here/src/dev/phonestation/StationHost.java" \
  "$here/src/dev/phonestation/LocalEventWait.java" \
  "$here/src/dev/phonestation/link/LinkFrame.java" \
  "$here/src/dev/phonestation/link/LinkAuth.java" \
  "$here/src/dev/phonestation/link/LinkInvite.java" \
  "$here/src/dev/phonestation/link/LinkQr.java" \
  "$here/src/dev/phonestation/link/LinkSafety.java" \
  "$here/src/dev/phonestation/link/LinkSeal.java" \
  "$here/src/dev/phonestation/link/LinkSealPolicy.java" \
  "$here/src/dev/phonestation/link/LinkSealSession.java" \
  "$here/src/dev/phonestation/link/LinkFlow.java" \
  "$here/src/dev/phonestation/link/LinkEngine.java" \
  "$here/src/dev/phonestation/link/LinkMux.java" \
  "$here/src/dev/phonestation/link/LinkReceipts.java" \
  "$here/src/dev/phonestation/link/ReceiptReader.java" \
  "$here/src/dev/phonestation/link/LinkEvents.java" \
  "$here/src/dev/phonestation/link/LinkRoute.java" \
  "$here/src/dev/phonestation/link/LocalWire.java" \
  "$here/src/dev/phonestation/link/OfferBoundary.java" \
  "$here/src/dev/phonestation/link/LocalLink.java" \
  "$here/src/dev/phonestation/link/DirectAddress.java" \
  "$here/src/dev/phonestation/link/RemoteLink.java" \
  "$here/src/dev/phonestation/ClipboardState.java" \
  "$here/src/dev/phonestation/ClipboardAvailability.java" \
  "$here/src/dev/phonestation/HealthStatus.java" \
  "$here/src/dev/phonestation/DeviceKeyReport.java" \
  "$here/src/dev/phonestation/NotificationSyncState.java" \
  "$here/src/dev/phonestation/NotificationAppPage.java" \
  "$here/src/dev/phonestation/MicrophoneLease.java" \
  "$here/src/dev/phonestation/ClipboardMethods.java" \
  "$here/src/dev/phonestation/ShellRequest.java" \
  "$here/src/dev/phonestation/OperationJobs.java" \
  "$here/src/dev/phonestation/TerminalJobs.java" \
  "$here/src/dev/phonestation/ShellRunner.java" \
  "$here/src/dev/phonestation/ScreenCapture.java" \
  "$here/src/dev/phonestation/ScreenPackets.java" \
  "$here/src/dev/phonestation/ScreenRoute.java" \
  "$here/src/dev/phonestation/ProjectionHandoff.java" \
  "$here/src/dev/phonestation/ProjectionSessions.java" \
  "$here/src/dev/phonestation/DeskContract.java" \
  "$here/src/dev/phonestation/SendContract.java" \
  "$here/src/dev/phonestation/RedesignContract.java" \
  "$here/src/dev/phonestation/SharingStopContract.java" \
  "$here/src/dev/phonestation/DeskPolicy.java" \
  "$here/src/dev/phonestation/VisualPolicy.java" \
  "$here/src/dev/phonestation/HomeHeroLayout.java" \
  "$here/src/dev/phonestation/SendJournal.java" \
  "$here/src/dev/phonestation/SendCoordinator.java" \
  "$here/src/dev/phonestation/SettingCoordinator.java" \
  "$here/src/dev/phonestation/AppMic.java" \
  "$here/src/dev/phonestation/StorageScan.java" \
  "$here/src/dev/phonestation/StorageClean.java" \
  "$here/src/dev/phonestation/CleanContract.java" \
  "$here/src/dev/phonestation/CleanStore.java" \
  "$here/src/dev/phonestation/CleanBatch.java" \
  "$here/src/dev/phonestation/CallFailure.java" \
  "$here/src/dev/phonestation/MediaCatalog.java" \
  "$here/src/dev/phonestation/MediaLibrary.java" \
  "$here/src/dev/phonestation/MediaPages.java" \
  "$here/src/dev/phonestation/AppGuard.java" \
  "$here/src/dev/phonestation/AppFolderLayout.java" \
  "$here/src/dev/phonestation/AppFolderLink.java" \
  "$here/src/dev/phonestation/AppCatalog.java" \
  "$here/src/dev/phonestation/AppPinWait.java" \
  "$here/src/dev/phonestation/AppPinScript.java" \
  "$here/src/dev/phonestation/AppPinSteps.java" \
  "$here/src/dev/phonestation/PinConfirm.java" \
  "$here/src/dev/phonestation/AppUninstallScript.java" \
  "$here/src/dev/phonestation/AppUninstallSession.java" \
  "$here/src/dev/phonestation/UninstallConfirm.java" \
  "$here/src/dev/phonestation/ActivityLog.java" \
  "$here/src/dev/phonestation/ActivitySelection.java" \
  "$here/src/dev/phonestation/CameraCatalog.java" \
  "$here/src/dev/phonestation/DirectoryListing.java" \
  "$here/src/dev/phonestation/DirectorySpeed.java" \
  "$here/src/dev/phonestation/FileOps.java" \
  "$here/src/dev/phonestation/SharePaths.java" \
  "$here/src/dev/phonestation/SharePull.java" \
  "$here/src/dev/phonestation/SharePeer.java" \
  "$here/src/dev/phonestation/McpProtocol.java" \
  "$here/src/dev/phonestation/McpCatalog.java" \
  "$here/src/dev/phonestation/LoopbackBoundary.java" \
  "$here/src/dev/phonestation/McpHttp.java" \
  "$here/src/dev/phonestation/LinkTools.java" \
  "$here/src/dev/phonestation/LinkGrants.java" \
  "$here/src/dev/phonestation/LinkPairing.java" \
  "$here/src/dev/phonestation/LinkPairDesk.java" \
  "$here/src/dev/phonestation/LinkSealStore.java" \
  "$here/src/dev/phonestation/LinkPort.java" \
  "$here/src/dev/phonestation/LinkLiveEvents.java" \
  "$here/src/dev/phonestation/InstallPath.java" \
  "$here/src/dev/phonestation/LinkSnapshots.java" \
  "$here/src/dev/phonestation/LinkRemote.java" \
  "$here/test/KeeperPolicyTest.java" \
  "$here/test/WirelessBeaconTest.java" \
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
  "$here/test/FindPhoneSessionTest.java" \
  "$here/test/FindPhoneVolumeTest.java" \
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
  "$here/test/OperationContractTest.java" \
  "$here/test/FilePolicyTest.java" \
  "$here/test/FileOpsTest.java" \
  "$here/test/DirectoryListingTest.java" \
  "$here/test/StorageScanTest.java" \
  "$here/test/CleanBatchTest.java" \
  "$here/test/CleanStoreTest.java" \
  "$here/test/MediaLibraryTest.java" \
  "$here/test/GalleryIndexTest.java" \
  "$here/test/GallerySessionTest.java" \
  "$here/test/GalleryWireTest.java" \
  "$here/test/AppGuardTest.java" \
  "$here/test/AppFolderLayoutTest.java" \
  "$here/test/AppFolderLinkTest.java" \
  "$here/test/AppCatalogTest.java" \
  "$here/test/AppUninstallScriptTest.java" \
  "$here/test/AppUninstallSessionTest.java" \
  "$here/test/UninstallConfirmTest.java" \
  "$here/test/ActivityLogTest.java" \
  "$here/test/ActivitySelectionTest.java" \
  "$here/test/ReceiptReaderTest.java" \
  "$here/test/CameraCatalogTest.java" \
  "$here/test/StayAwakeTest.java" \
  "$here/test/ScreenCaptureTest.java" \
  "$here/test/ScreenRouteTest.java" \
  "$here/test/DeskPolicyTest.java" \
  "$here/test/SendContractTest.java" \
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
  "$here/test/NotificationAppPageTest.java" \
  "$here/test/MicrophoneLeaseTest.java" \
  "$here/test/AppPinScriptTest.java" \
  "$here/test/AppPinWaitTest.java" \
  "$here/test/LinkInviteTest.java" \
  "$here/test/LinkSealPolicyTest.java" \
  "$here/test/PinConfirmTest.java" \
  "$here/test/SharePathsTest.java" \
  "$here/test/SharePullTest.java" \
  "$here/test/SharingStopBoundaryTest.java" \
  "$here/test/VisualPolicyTest.java" \
  "$here/test/HomeHeroLayoutTest.java"
java -cp "$work/policy" dev.phonestation.KeeperPolicyTest
java -cp "$work/policy" dev.phonestation.WirelessBeaconTest
java -cp "$work/policy" dev.phonestation.WirelessControlTest
java -cp "$work/policy" dev.phonestation.InstallRecoveryTest
java -cp "$work/policy" dev.phonestation.KeeperCopyTest
java -cp "$work/policy" dev.phonestation.HostLinkTest
java -cp "$work/policy" dev.phonestation.RelayRetryTest
java -cp "$work/policy" dev.phonestation.RelayConnectionTest
java -cp "$work/policy" dev.phonestation.RemoteChannelTest
java -cp "$work/policy" dev.phonestation.EventLeaseTest
java -cp "$work/policy" dev.phonestation.RelayProfileTest
java -cp "$work/policy" dev.phonestation.RemotePolicyTest
java -cp "$work/policy" dev.phonestation.FeaturePolicyTest
java -cp "$work/policy" dev.phonestation.FindPhoneSessionTest
java -cp "$work/policy" dev.phonestation.FindPhoneVolumeTest
java -cp "$work/policy" dev.phonestation.AlertNoteTest
java -cp "$work/policy" dev.phonestation.AlertSoundPlanTest
java -cp "$work/policy" dev.phonestation.AlertSenderTest
java -cp "$work/policy" dev.phonestation.PermissionCopyTest
java -cp "$work/policy" dev.phonestation.McpHelpTest
java -cp "$work/policy" dev.phonestation.McpStatusTest
java -cp "$work/policy" dev.phonestation.AboutCopyTest
java -cp "$work/policy" dev.phonestation.StationNoteTest
(cd "$repo" && java -cp "$work/policy" dev.phonestation.StationTextTest)
(cd "$repo" && java -cp "$work/policy" dev.phonestation.UsageCountersTest)
java -cp "$work/policy" dev.phonestation.HelperPinsTest
java -cp "$work/policy" dev.phonestation.LocalEventWaitTest
java -cp "$work/policy" dev.phonestation.LinkVectorTest
java -cp "$work/policy" dev.phonestation.LinkFlowTest
java -cp "$work/policy" dev.phonestation.LinkEngineTest
java -cp "$work/policy" dev.phonestation.LinkReceiptTest
java -cp "$work/policy" dev.phonestation.LocalLinkTest
java -cp "$work/policy" dev.phonestation.DirectAddressTest
(cd "$repo" && java -cp "$work/policy" dev.phonestation.RemoteLinkTest)
(cd "$repo" && java -cp "$work/policy" dev.phonestation.CrossLinkTest)
java -cp "$work/policy" dev.phonestation.LinkEventTest
java -cp "$work/policy" dev.phonestation.JsonTest
java -cp "$work/policy" dev.phonestation.OperationContractTest
java -cp "$work/policy" dev.phonestation.FilePolicyTest
java -cp "$work/policy" dev.phonestation.FileOpsTest
java -cp "$work/policy" dev.phonestation.DirectoryListingTest
java -cp "$work/policy" dev.phonestation.StorageScanTest
java -cp "$work/policy" dev.phonestation.CleanBatchTest
java -cp "$work/policy" dev.phonestation.CleanStoreTest
java -cp "$work/policy" dev.phonestation.MediaLibraryTest
java -cp "$work/policy" dev.phonestation.GalleryIndexTest
java -cp "$work/policy" dev.phonestation.GallerySessionTest
java -cp "$work/policy" dev.phonestation.GalleryWireTest
java -cp "$work/policy" dev.phonestation.AppGuardTest
java -cp "$work/policy" dev.phonestation.AppFolderLayoutTest
java -cp "$work/policy" dev.phonestation.AppFolderLinkTest
java -cp "$work/policy" dev.phonestation.AppCatalogTest
java -cp "$work/policy" dev.phonestation.AppUninstallScriptTest
java -cp "$work/policy" dev.phonestation.AppUninstallSessionTest
java -cp "$work/policy" dev.phonestation.UninstallConfirmTest
java -cp "$work/policy" dev.phonestation.ActivityLogTest
java -cp "$work/policy" dev.phonestation.ActivitySelectionTest
java -cp "$work/policy" dev.phonestation.ReceiptReaderTest
java -cp "$work/policy" dev.phonestation.CameraCatalogTest
java -cp "$work/policy" dev.phonestation.StayAwakeTest
java -cp "$work/policy" dev.phonestation.ScreenCaptureTest
java -cp "$work/policy" dev.phonestation.ScreenRouteTest
java -cp "$work/policy" dev.phonestation.DeskPolicyTest
java -cp "$work/policy" dev.phonestation.SendContractTest
java -cp "$work/policy" dev.phonestation.AppMicTest
java -cp "$work/policy" dev.phonestation.McpProtocolTest
java -cp "$work/policy" dev.phonestation.McpHttpTest
java -cp "$work/policy" dev.phonestation.LinkHttpTest
java -cp "$work/policy:$websocket_cp" dev.phonestation.WebSocketServerCostTest
java -cp "$work/policy" dev.phonestation.McpLoopbackTest
java -cp "$work/policy" dev.phonestation.OperationJobsTest
java -cp "$work/policy" dev.phonestation.TerminalJobsTest
java -cp "$work/policy" dev.phonestation.ShellRunnerTest
java -cp "$work/policy" dev.phonestation.ClipboardStateTest
java -cp "$work/policy" dev.phonestation.HealthStatusTest
java -cp "$work/policy" dev.phonestation.DeviceKeyReportTest
java -cp "$work/policy" dev.phonestation.NotificationSyncStateTest
java -cp "$work/policy" dev.phonestation.NotificationAppPageTest
java -cp "$work/policy" dev.phonestation.MicrophoneLeaseTest
java -cp "$work/policy" dev.phonestation.AppPinScriptTest
java -cp "$work/policy" dev.phonestation.AppPinWaitTest
java -cp "$work/policy:$zxing_cp" dev.phonestation.LinkInviteTest
java -cp "$work/policy" dev.phonestation.LinkSealPolicyTest
java -cp "$work/policy" dev.phonestation.PinConfirmTest
java -cp "$work/policy" dev.phonestation.SharePathsTest
java -cp "$work/policy" dev.phonestation.SharePullTest
java -cp "$work/policy" dev.phonestation.SharingStopBoundaryTest
java -cp "$work/policy" dev.phonestation.VisualPolicyTest
java -cp "$work/policy" dev.phonestation.HomeHeroLayoutTest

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
  "$work/gen/dev/phonestation/R.java" \
  "$here"/src/dev/phonestation/*.java \
  "$here"/src/dev/phonestation/link/*.java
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
# 签过名的钥匙不放进 build/。删掉构建目录或换一台电脑时，把 phone-station.keystore 拷到同一路径再编，才不用卸掉重装。
ks_dir=${PHONE_STATION_KEY_DIR:-$HOME/.phonestation}
legacy=$repo/build/phone-station.keystore
if [[ ! -f $legacy && -f $repo/build/adb-keep.keystore ]]; then
  legacy=$repo/build/adb-keep.keystore
fi
if ! signing_output=$(python3 "$here/signing_key.py" "$ks_dir" "$legacy"); then
  exit 1
fi
signing_paths=("${(@f)signing_output}")
ks=${signing_paths[1]}
ks_password=${signing_paths[2]}

out=$repo/build/phone-app.apk
"$bt/zipalign" -f 4 "$work/unsigned.apk" "$work/aligned.apk"
"$bt/apksigner" sign \
  --ks "$ks" \
  --ks-key-alias phonestation \
  --ks-pass "file:$ks_password" \
  --out "$out" \
  "$work/aligned.apk"
print -r -- "写入 $out"
