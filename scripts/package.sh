#!/bin/bash
# Pack what scripts/build*.sh built into one data.tgz per Solar2D platform, the
# one packer for both a local install (install-local.sh) and a release (the
# files attached to the public tag), so what is tested here is what ships:
#   iphone, iphone-sim, android   each built platform directory
#   mac-sim, win32-sim            the Simulator's plugin_togohq.lua, the Lua bridge
# Each archive holds the directory's files at its root — no "./" entries and no
# hidden files — as the Free Plugins Directory's archives do.
#
#   scripts/package.sh <out-dir>   writes <out-dir>/<platform>.tgz, prints each path
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
BUILT=${SOLAR2D_BUILT:-$HERE/build/plugin}
OUT=${1:?usage: scripts/package.sh <out-dir>}
mkdir -p "$OUT"

pack() {
  local from=$1 platform=$2
  (cd "$from" && COPYFILE_DISABLE=1 tar -czf "$OUT/$platform.tgz" -- *)
  echo "$OUT/$platform.tgz"
}

for platform in iphone iphone-sim android; do
  if [ -d "$BUILT/$platform" ]; then pack "$BUILT/$platform" "$platform"; fi
done
if [ -f "$BUILT/plugin_togohq.lua" ]; then
  SIM=$(mktemp -d)
  trap 'rm -rf "$SIM"' EXIT
  cp "$BUILT/plugin_togohq.lua" "$SIM/plugin_togohq.lua"
  for platform in mac-sim win32-sim; do pack "$SIM" "$platform"; done
fi
