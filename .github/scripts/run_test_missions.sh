#!/bin/bash
# Usage: run_test_missions.sh <shard> <shard count> <baseline log dir> <log dir>
# Smoke-tests every <shard count>-th mission in singleplayer/mission-api-tests, starting at index <shard>.
# Writes a table of results to the job summary and fails when any mission failed.
# A mission fails when it does not load, does not end with game over, or when it logs a "new" error line.
# The error baseline is checked from <baseling log dir>.
# A mission with test variables also fails when a test fails or errors, or when it writes no test results.
set -uo pipefail

SHARD=$1
SHARD_COUNT=$2
BASELINES=$3
LOGS=$4

# These missions are meant to fail validation, so they must not load.
EXPECTED_LOAD_FAILURES=" singleplayer/mission-api-tests/validation_test.lua "
# These missions wait for player input that we can't test yet, so they are skipped.
MISSIONS_NEEDING_A_PLAYER=" singleplayer/mission-api-tests/pause_test.lua "
# These missions test behavior that is not built yet, so their tests must fail until it is.
# squad_retaliation_test.lua: BAR-production#1938, a campaign AI squad does not fight back when hit.
KNOWN_FAILURES=" singleplayer/mission-api-tests/squad_retaliation_test.lua "

summary=${GITHUB_STEP_SUMMARY:-/dev/null}
failed=0
{
  echo "### Test missions, shard $SHARD"
  echo
  echo "| Mission | Result |"
  echo "|---|---|"
} >> "$summary"

index=0
for mission in singleplayer/mission-api-tests/*.lua; do
  ((index++ % SHARD_COUNT == SHARD)) || continue

  name=$(basename "$mission" .lua)
  if [[ $MISSIONS_NEEDING_A_PLAYER == *" $mission "* ]]; then
    echo "| $name | skipped: needs a player |" >> "$summary"
    continue
  fi
  log="$LOGS/$name.log"
  startScript=$(bash .github/scripts/test_mission_start_script.sh "$mission")
  baseline="$BASELINES/$(basename "$startScript" .txt).log"
  # Written by dbg_mission_test_results.lua into the mounted testlog directory.
  results="tools/headless_testing/testlog/results-$name.json"
  rm -f "$results"

  echo "::group::$name ($startScript)"
  result=passed
  if ! bash .github/scripts/run_test_mission.sh "$startScript" "$mission" "$log"; then
    result="did not run to its end"
  elif [[ $EXPECTED_LOAD_FAILURES == *" $mission "* ]]; then
    grep -qF '[Mission API] Mission not loaded' "$log" || result="loaded, but is meant to fail validation"
  elif grep -qF '[Mission API] Mission not loaded' "$log"; then
    result="did not load: $(grep -m1 -F '[Mission API] Mission not loaded' "$log" | sed -E 's/^.*Mission not loaded: //')"
  elif ! newErrors=$(bash .github/scripts/new_error_lines.sh "$baseline" "$log"); then
    result="no baseline game for $(basename "$startScript")"
  elif [ -n "$newErrors" ]; then
    result="$(wc -l <<< "$newErrors") error line(s) the baseline does not log"
    echo "$newErrors"
  elif grep -qE "['\"]test\.[A-Za-z]" "$mission"; then
    if [ ! -s "$results" ]; then
      result="wrote no test results"
    elif [[ $KNOWN_FAILURES == *" $mission "* ]]; then
      cp "$results" "$LOGS/"
      if GITHUB_STEP_SUMMARY=/dev/null bash .github/scripts/check_integration_results.sh "$results" "$name" > /dev/null; then
        result="its tests pass, so remove it from KNOWN_FAILURES"
      else
        result="known failure"
      fi
    else
      cp "$results" "$LOGS/"
      bash .github/scripts/check_integration_results.sh "$results" "Test mission $name" || result="a test failed or errored"
    fi
  fi
  echo "::endgroup::"

  if [ "$result" != passed ] && [ "$result" != "known failure" ]; then
    failed=1
    echo "::error title=Test mission failed::$name: $result"
  fi
  echo "| $name | ${result//|/\\|} |" >> "$summary"
done

exit $failed
