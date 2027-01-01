#!/bin/bash
# Usage: test_mission_start_script.sh <mission file>
# Prints the start script a test mission runs:
# - the one in tools/StartScripts, or
# - the plain mission start script.
set -euo pipefail

header=$(sed -n '/^---/!q; p' "$1")
named=$(grep -m1 -oE 'startscript_[a-z0-9_]+' <<< "$header" || true)
echo "tools/StartScripts/${named:-startscript_mission_api_test_quicksilver}.txt"
