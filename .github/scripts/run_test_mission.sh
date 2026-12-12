#!/bin/bash
# Usage: run_test_mission.sh <start script> <mission file, or "" for a game without one> <console log>
# Needs: CAMPAIGN_AI_DIR (docker-compose.missions.yml).
# Runs headless with a given start script and mission entry point, sped up, until a natural quit or forced expiry.
# The Autoquit widget quits after a game over and copies the game's output to <console log>.
# Fails loudly when LuaUI or LuaRules cannot load, when the game stops other than a game over, or at RUN_SECONDS.
set -uo pipefail

START_SCRIPT=$1
MISSION=$2
LOG=$3

COMPOSE=(docker compose -f tools/headless_testing/docker-compose.yml -f tools/headless_testing/docker-compose.missions.yml)
QUIT_FRAME=10800 # 6 minutes of game time
GAME_SPEED=100 # an upper bound; the server slows the game to what the CPU can simulate
RUN_SECONDS=540 # QUIT_FRAME at real time, includes loading so let it be a bit overlong

stop_game() {
  echo "::error title=Test mission did not run::${MISSION:-No mission}: $1"
  "${COMPOSE[@]}" kill > /dev/null 2>&1
  exit 1
}

[ -f "$START_SCRIPT" ] || stop_game "$START_SCRIPT does not exist."
mkdir -p tools/headless_testing/testlog "$(dirname "$LOG")"
missionOptions=""
if [ -n "$MISSION" ]; then
  missionOptions=$(python3 -c '
import base64, json, sys, zlib
print(base64.urlsafe_b64encode(zlib.compress(json.dumps({"entryPoint": sys.argv[1]}).encode())).decode())
' "$MISSION") || exit 1
fi

# The start script's mission is replaced, and the speed and quit frame are added to its modoptions.
awk -v missionOptions="$missionOptions" -v speed="$GAME_SPEED" -v quitFrame="$QUIT_FRAME" '
  tolower($0) ~ /^[ \t]*missionoptions[ \t]*=/ { next }
  tolower($0) ~ /^[ \t]*\[modoptions\]/ { inModoptions = 1 }
  { print }
  inModoptions && /\{/ {
    if (missionOptions != "") printf "\t\tmissionoptions = %s;\n", missionOptions
    printf "\t\tminspeed = %s;\n\t\tmaxspeed = %s;\n\t\tdebugcommands = %s:quitforce;\n", speed, speed, quitFrame
    inModoptions = 0
  }
' "$START_SCRIPT" > tools/headless_testing/testlog/startscript.txt
grep -q '^\s*debugcommands' tools/headless_testing/testlog/startscript.txt || stop_game "$START_SCRIPT has no [modoptions] section."

exec 3> "$LOG"
"${COMPOSE[@]}" rm --force --stop bar > /dev/null 2>&1
BAR_STARTSCRIPT=testlog/startscript.txt "${COMPOSE[@]}" up --no-build --detach || exit 1

deadline=$((SECONDS + RUN_SECONDS))
quitFrame=""
while true; do
  remaining=$((deadline - SECONDS))
  ((remaining > 0)) || stop_game "The game was still running after $RUN_SECONDS seconds."
  IFS= read -r -t "$remaining" line
  status=$?
  ((status > 128)) && stop_game "The game was still running after $RUN_SECONDS seconds."
  ((status == 0)) || break

  printf '%s\n' "$line" >&3
  case "$line" in
  *LuaUI::RunCallInTraceback*callin=LoadCode* | *LuaRules::RunCallInTraceback*callin=LoadCode*)
    stop_game "${line//%/%25}"
    ;;
  *"Executing debugcommand, quitforce"* | *"<autoquit> Autoquit sending quit command."*)
    [[ $line =~ \[f=0*([0-9]+)\] ]] && quitFrame=${BASH_REMATCH[1]:-0}
    ;;
  esac
done < <("${COMPOSE[@]}" logs --follow --no-log-prefix bar)

[ -n "$quitFrame" ] || stop_game "The game stopped before frame $QUIT_FRAME without a game over."
echo "${MISSION:-No mission}: quit at frame $quitFrame after $((SECONDS - deadline + RUN_SECONDS)) seconds."
