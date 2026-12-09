#!/bin/zsh
# 编译单进程手机麦克风采集 DEX（供 Mac App 随包下发并在 Android 15 Shell 下运行）。
set -euo pipefail
here=${0:A:h}
repo=${here:h:h:h}
out=${1:-$repo/build/.phone-station/mic-agent.dex}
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
if [[ -z $bt || ! -x $bt/d8 ]]; then
  print -u2 -- "找不到 d8。先安装：android sdk install build-tools/35.0.0"
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

javac --release 17 -d "$work/test-classes" \
  "$here/MicrophoneAgentCore.java" "$here/MicrophoneAgentCoreTest.java"
java -cp "$work/test-classes" MicrophoneAgentCoreTest

javac --release 17 -cp "$jar" -d "$work/classes" \
  "$here/MicrophoneAgentCore.java" "$here/MicrophoneAgent.java"
mkdir -p "$work/dex" "${out:h}"
"$bt/d8" --min-api 34 --lib "$jar" --output "$work/dex" "$work/classes"/*.class
mv -f "$work/dex/classes.dex" "$out"
print -r -- "已生成 $out"
