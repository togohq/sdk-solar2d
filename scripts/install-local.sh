#!/bin/bash
# Put the plugin where Solar2D looks first, for this machine only:
#   ~/Solar2DPlugins/ai.togohq/plugin.togohq/<platform>/data.tgz   (each platform, packed by package.sh)
#   ~/Library/Application Support/Corona/Simulator/Plugins/plugin_togohq.lua   (the Simulator)
# A copy in ~/Solar2DPlugins wins over the Free Plugins Directory, so this prints
# the version it installs; delete the folder to go back to the directory's.
# Installs whatever scripts/build*.sh have built under build/plugin.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
BUILT=$HERE/build/plugin
DEST=${SOLAR2D_PLUGINS:-$HOME/Solar2DPlugins}/ai.togohq/plugin.togohq
SIMULATOR=${SOLAR2D_SIMULATOR_PLUGINS:-$HOME/Library/Application Support/Corona/Simulator/Plugins}
VERSION=$(sed -n 's/^local SDK_VERSION = "\(.*\)"$/\1/p' "$HERE/lua/togohq.lua")

installed=0
# The same archives a release attaches (scripts/package.sh), one per platform.
PACKED=$(mktemp -d)
trap 'rm -rf "$PACKED"' EXIT
SOLAR2D_BUILT="$BUILT" "$HERE/scripts/package.sh" "$PACKED/archives" > "$PACKED/list"
while read -r archive; do
  platform=$(basename "$archive" .tgz)
  rm -rf "${DEST:?}/$platform"
  mkdir -p "$DEST/$platform"
  cp "$archive" "$DEST/$platform/data.tgz"
  echo "install-local: plugin.togohq $VERSION for $platform -> $DEST/$platform/data.tgz"
  installed=$((installed + 1))
done < "$PACKED/list"
if [ -f "$BUILT/plugin_togohq.lua" ]; then
  mkdir -p "$SIMULATOR"
  cp "$BUILT/plugin_togohq.lua" "$SIMULATOR/plugin_togohq.lua"
  echo "install-local: plugin.togohq $VERSION for the Simulator -> $SIMULATOR/plugin_togohq.lua"
  installed=$((installed + 1))
fi
if [ "$installed" -eq 0 ]; then
  echo "install-local: nothing is built; run scripts/build.sh first." >&2
  exit 1
fi
echo "install-local: this copy overrides every other source of plugin.togohq on this machine; delete $DEST when done."
