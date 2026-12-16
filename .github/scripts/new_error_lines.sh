#!/bin/bash
# Usage: new_error_lines.sh <baseline console log> <console log>
# Prints the error lines of <console log> that <baseline console log> does not have, ignoring timestamps, frame
# numbers, and addresses.
set -euo pipefail

for log in "$1" "$2"; do
  [ -r "$log" ] || { echo "new_error_lines.sh: cannot read $log" >&2; exit 2; }
done

error_lines() {
  { grep -aE '\[t=[^]]*\](\[f=-?[0-9]+\])? (\[[^]]+\] )?Error' "$1" || true; } \
    | sed -E 's/^.*\[t=[^]]*\](\[f=-?[0-9]+\])? //; s/0x[0-9a-fA-F]+/0x/g' \
    | sort -u
}

comm -13 <(error_lines "$1") <(error_lines "$2")
