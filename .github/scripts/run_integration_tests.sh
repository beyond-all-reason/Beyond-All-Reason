#!/bin/bash
# Usage: run_integration_tests.sh <console log>
# Runs the headless game and copies its output to <console log>.
# Its purpose is to fail immediately once the tests cannot run:
# LuaUI or LuaRules failed to load, or runtestsheadless fails.
set -uo pipefail

LOG=$1
COMPOSE=(docker compose -f tools/headless_testing/docker-compose.yml)

# Wait out a silent log.
REPLY_SECONDS=60

stop_game() {
  echo "::error title=Integration tests cannot run::$1"
  "${COMPOSE[@]}" kill > /dev/null 2>&1
  exit 1
}

mkdir -p "$(dirname "$LOG")"
exec 3> "$LOG"
"${COMPOSE[@]}" up --no-build --detach || exit 1

commandFrame=""
while true; do
  if [ -n "$commandFrame" ]; then
    IFS= read -r -t "$REPLY_SECONDS" line
    status=$?
    if [ $status -gt 128 ]; then
      stop_game "The test runner did not answer runtestsheadless within $REPLY_SECONDS seconds."
    fi
  else
    IFS= read -r line
    status=$?
  fi
  [ $status -eq 0 ] || break

  printf '%s\n' "$line"
  printf '%s\n' "$line" >&3

  case "$line" in
  *LuaUI::RunCallInTraceback*callin=LoadCode* | *LuaRules::RunCallInTraceback*callin=LoadCode*)
    stop_game "${line//%/%25}"
    ;;
  *"Executing debugcommand, runtestsheadless"*)
    [[ $line =~ \[f=0*([0-9]+)\] ]] && commandFrame=${BASH_REMATCH[1]:-0}
    ;;
  *"[Test Runner]"*)
    commandFrame=""
    ;;
  *)
    if [ -n "$commandFrame" ] && [[ $line =~ \[f=0*([0-9]+)\] ]] && ((${BASH_REMATCH[1]:-0} > commandFrame)); then
      stop_game "The test runner did not answer runtestsheadless on frame $commandFrame."
    fi
    ;;
  esac
done < <("${COMPOSE[@]}" logs --follow --no-log-prefix bar)
