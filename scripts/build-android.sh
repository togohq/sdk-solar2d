#!/bin/bash
# Build plugin.togohq for Android: plugin.togohq.aar (LuaLoader and the bridge,
# togohq.lua embedded) and corona.gradle, which brings ai.togohq:sdk-android into
# the game from Togo's Maven repository. Writes build/plugin/android, the contents
# of one data.tgz.
#
# Where the SDKs live together (../android), sdk-android is first built into its
# own Maven bundle and corona.gradle lists that directory first, so the plugin
# runs against the SDK in this checkout. --release builds nothing from ../android
# and resolves sdk-android from maven.togohq.ai alone, at the version ../android
# says: the plugin is compiled against what a game will download, so an
# unreleased change there can never become a NoSuchMethodError in a game.
#
# Needs the Android SDK, and Solar2D Native for Corona's AAR:
#   CORONA_NATIVE  Solar2D Native, default /Applications/Corona-3731/Native
#   ANDROID_HOME   the Android SDK, default ~/Library/Android/sdk
set -euo pipefail

HERE=$(cd "$(dirname "$0")/.." && pwd)
RELEASE=0
[ "${1:-}" = "--release" ] && RELEASE=1
export CORONA_NATIVE=${CORONA_NATIVE:-/Applications/Corona-3731/Native}
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
SDK=$HERE/../android
OUT=$HERE/build/plugin/android

if [ ! -d "$ANDROID_HOME" ]; then
  echo "build-android: no Android SDK at $ANDROID_HOME; set ANDROID_HOME." >&2
  exit 1
fi
if [ ! -f "$CORONA_NATIVE/Corona/android/lib/gradle/Corona.aar" ]; then
  echo "build-android: Solar2D Native's Corona.aar is not under $CORONA_NATIVE. Install Solar2D, or set CORONA_NATIVE." >&2
  exit 1
fi

SDK_VERSION=""
LOCAL_REPO=""
if [ -f "$SDK/core/src/main/kotlin/ai/togohq/core/Envelope.kt" ]; then
  SDK_VERSION=$(sed -n 's/^internal const val SDK_VERSION = "\(.*\)"$/\1/p' "$SDK/core/src/main/kotlin/ai/togohq/core/Envelope.kt")
  if [ "$RELEASE" -eq 0 ]; then
    (cd "$SDK" && ./gradlew -q --console=plain :togo:publishReleasePublicationToBundleRepository)
    LOCAL_REPO=$SDK/togo/build/maven-bundle
  fi
fi
if [ "$RELEASE" -eq 1 ] && [ -n "$SDK_VERSION" ] && [ -n "${TOGO_SDK_ANDROID_VERSION:-}" ] && [ "$TOGO_SDK_ANDROID_VERSION" != "$SDK_VERSION" ]; then
  echo "build-android: --release ships the sdk-android version ../android says ($SDK_VERSION), not TOGO_SDK_ANDROID_VERSION=$TOGO_SDK_ANDROID_VERSION." >&2
  exit 1
fi
SDK_VERSION=${TOGO_SDK_ANDROID_VERSION:-$SDK_VERSION}
# A release build must not see the local bundle (android/build.gradle.kts).
[ "$RELEASE" -eq 1 ] && export TOGO_RELEASED_SDK_ONLY=1
if [ -z "$SDK_VERSION" ]; then
  echo "build-android: set TOGO_SDK_ANDROID_VERSION, the sdk-android version the plugin ships with." >&2
  exit 1
fi

(cd "$HERE/android" && ./gradlew -q --console=plain :plugin:assembleRelease -PtogoSdkAndroidVersion="$SDK_VERSION")

rm -rf "$OUT" && mkdir -p "$OUT"
cp "$HERE/android/plugin/build/outputs/aar/plugin-release.aar" "$OUT/plugin.togohq.aar"
repository=""
if [ "$RELEASE" -eq 0 ] && [ -n "$LOCAL_REPO" ]; then
  repository="maven { url \"$(cd "$LOCAL_REPO" && pwd)\" } \/\/ this checkout's sdk-android; a release build leaves it out"
fi
sed -e "s|// @LOCAL_REPOSITORY@|$repository|" -e "s|@SDK_ANDROID_VERSION@|$SDK_VERSION|" \
  "$HERE/android/plugin/corona.gradle" > "$OUT/corona.gradle"
echo "build-android: wrote $OUT (sdk-android $SDK_VERSION$([ -n "$repository" ] && echo ", from this checkout"))"
