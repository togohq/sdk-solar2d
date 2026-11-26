#!/bin/bash
# Point the sample (Corona/main.lua) at a write key and an ingest port on this
# machine: writes Corona/togo_dev.lua, which git ignores. Use a test key
# (togo_pkt_…), so the events show in the project's Live View.
#   scripts/sample-config.sh <write key> <ingest port>
# The iOS simulator reaches the Mac as 127.0.0.1, the Android emulator as 10.0.2.2.
set -euo pipefail
if [ $# -ne 2 ]; then
  echo "usage: scripts/sample-config.sh <write key> <ingest port>" >&2
  exit 1
fi
HERE=$(cd "$(dirname "$0")/.." && pwd)
cat > "$HERE/Corona/togo_dev.lua" <<LUA
-- Written by scripts/sample-config.sh. Not committed.
local host = system.getInfo( "platform" ) == "android" and "10.0.2.2" or "127.0.0.1"
return { writeKey = "$1", endpoint = "http://" .. host .. ":$2" }
LUA
echo "sample-config: wrote $HERE/Corona/togo_dev.lua"
