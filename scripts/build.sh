#!/bin/bash
# Build every part of plugin.togohq this machine can: the Simulator's file
# always, iOS with Xcode, Android with the Android SDK — each from Solar2D
# Native. Then scripts/install-local.sh puts them where Solar2D looks first.
# Pass --release for what ships: each platform built against the RELEASED SDK
# this checkout names, never the source beside it (build-ios.sh, build-android.sh).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
"$HERE/build-stub.sh"
"$HERE/build-ios.sh" "$@"
"$HERE/build-android.sh" "$@"
