#!/bin/bash
# plugin.togohq's tests, the ones that need no Solar2D install: the Lua API under
# plain Lua 5.1 (what Solar2D runs), the Swift adapter on macOS, and the Android
# bridge on the JVM. Each REFUSES, never skips, when its tool is missing: a
# skipped suite exits 0, and `pnpm test:sdks` reads exit codes.
#
# The plugin's own builds, which need Solar2D Native, and the sample on a
# simulator and an emulator, are run by hand: the README says how.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)

LUA=${LUA:-lua}
if ! command -v "$LUA" >/dev/null 2>&1 || ! "$LUA" -v 2>&1 | grep -q "Lua 5\.1"; then
  echo "solar2d test: REFUSING — Lua 5.1 is not installed (Solar2D runs 5.1; on macOS: brew install lua@5.1, or set LUA)." >&2
  exit 1
fi
(cd "$HERE/lua" && "$LUA" test/run.lua)

if ! command -v swift >/dev/null 2>&1; then
  echo "solar2d test: REFUSING — swift is not installed, so the iOS adapter cannot be tested." >&2
  exit 1
fi
(cd "$HERE/ios/TogoSolar2D" && swift test)

# The bridge compiles against sdk-android's Maven bundle, built from ../android.
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
if [ ! -d "$ANDROID_HOME" ]; then
  echo "solar2d test: REFUSING — no Android SDK at $ANDROID_HOME, so the Android bridge cannot be tested." >&2
  exit 1
fi
(cd "$HERE/../android" && ./gradlew -q --console=plain :togo:publishReleasePublicationToBundleRepository)
(cd "$HERE/android" && ./gradlew --console=plain :bridge:testDebugUnitTest)
echo "solar2d test: every suite passed"
