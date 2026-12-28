#!/bin/bash
# Usage: check_integration_results.sh <results.json> <title>
# Fails when the headless run has no readable report, or a test that failed or errored.
# Writes the result under <title> to the job summary and ci-report.md.
set -euo pipefail

RESULTS=$1
TITLE=$2

# A missing or unparseable report means the run did not get far
# enough to produce one, which is a failure regardless of code.
if [ ! -s "$RESULTS" ] || ! jq -e . "$RESULTS" > /dev/null 2>&1; then
  echo "::error title=No report for $TITLE::$RESULTS is missing or unreadable, so the suite did not run to completion. Check the Run Tests step above."
  echo "### $TITLE" >> "$GITHUB_STEP_SUMMARY"
  echo "" >> "$GITHUB_STEP_SUMMARY"
  echo "No readable report was produced, so the suite did not run to completion." >> "$GITHUB_STEP_SUMMARY"
  exit 1
fi

# `err` is an empty Lua table for a passing test. Failures have to be selected by type.
# An error has `err.type` "error": the test could not reach its verdict.
jq '[ .tests[]? | select((.err | type) == "object" and (.err.message // null) != null) ]' \
  "$RESULTS" > failures.json

failed=$(jq '[ .[] | select(.err.type != "error") ] | length' failures.json)
errored=$(jq '[ .[] | select(.err.type == "error") ] | length' failures.json)
passed=$(jq -r '.stats.passes // 0' "$RESULTS")
skipped=$(jq -r '.stats.skipped // 0' "$RESULTS")
total=$(jq -r '.stats.tests // 0' "$RESULTS")
secs=$(jq -r '((.stats.duration // 0) / 1000) | floor' "$RESULTS")

echo "$total test(s): $passed passed, $failed failed, $errored errored, $skipped skipped, in ${secs}s."

# Written for the CI Results comment to pick up as well as for the
# job summary, so both tell the same story from the same source.
unsuccessful=$((failed + errored))
{
  if [ "$unsuccessful" -eq 0 ]; then
    echo "### $TITLE passed"
    echo
    echo "$passed passed, $skipped skipped, in ${secs}s."
  else
    echo "### $TITLE failed"
    echo
    echo "$failed of $total failed and $errored errored. $passed passed, $skipped skipped, in ${secs}s."
    echo
    echo "| Test | Result | Message |"
    echo "| --- | --- | --- |"
    jq -r '.[0:50][]
           | "| `\(.fullTitle | gsub("\\|"; "\\|"))` | \(if .err.type == "error" then "error" else "failed" end) | \(.err.message | gsub("\\|"; "\\|") | gsub("[\r\n]+"; " ")) |"' \
      failures.json
    if [ "$unsuccessful" -gt 50 ]; then
      echo
      echo "_Showing 50 of $unsuccessful; the artifact contains every one._"
    fi
  fi
} > "$RUNNER_TEMP/report.md"
tee -a ci-report.md < "$RUNNER_TEMP/report.md" >> "$GITHUB_STEP_SUMMARY"

# Github actions caps annotations per suite to ten.
jq -r --arg title "$TITLE" '.[0:10][]
       | "::error title=\($title): a test \(if .err.type == "error" then "errored" else "failed" end)::\(.fullTitle): \(.err.message | gsub("%"; "%25") | gsub("\r"; "%0D") | gsub("\n"; "%0A"))"' \
  failures.json

if [ "$unsuccessful" -ne 0 ]; then
  exit 1
fi
