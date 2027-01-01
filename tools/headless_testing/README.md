# Headless automated integration testing using docker compose

If running from this directory, run `docker compose up`

If running from the root directory of this repository, run `docker compose -f tools/headless_testing/docker-compose.yml up`

## Running without docker, against an installed BAR client

If you already have BAR installed, its launcher has downloaded engines and maps that can be reused directly. This
skips the image build and runs in well under a minute.

Requires this repository to be the game at `$BAR_DATA/games/BAR.sdd` and the map `Supreme Isthmus v2.1` to be
downloaded (the startscript's map — play it once, or fetch it with `pr-downloader --download-map`).

```sh
# Data directory of the installed client. Flatpak shown; native installs use the launcher's data dir.
BAR_DATA=~/.var/app/info.beyondallreason.bar/data

mkdir -p "$BAR_DATA/testlog"   # results are dropped here; without it nothing is written
"$BAR_DATA/engine/<engine-version>/spring-headless" \
    --isolation --write-dir "$BAR_DATA" \
    "$BAR_DATA/games/BAR.sdd/tools/headless_testing/startscript.txt"
```

The engine quits by itself when the run finishes. Results land in `$BAR_DATA/testlog/results.json`, and the
per-test `PASS` / `FAIL` / `SKIP` lines are in the console output and `$BAR_DATA/infolog.txt`.

Do not use `start.sh` for this: it deletes `LuaUI/Config` in the write directory, which is disposable in the
container but is your real configuration in an installed client.

## Running on a holiday date

Holiday content loads only in a game dated inside its event (`common/holidays.lua`). To run the suite on a date, add
`date_year`, `date_month`, and `date_day` to the start script's `[MODOPTIONS]`. With docker compose, put that start
script in `testlog/` and name it in `BAR_STARTSCRIPT`:

```sh
BAR_STARTSCRIPT=testlog/startscript.txt docker compose up
```

## test file locations
Some tests exist in
 - [common/testing/infologtest.lua](../../common/testing/infologtest.lua)
 - [luaui/Tests/cmd_blueprint/test_cmd_blueprint_filter.lua](../../luaui/Tests/cmd_blueprint/test_cmd_blueprint_filter.lua)
 - [luaui/Tests/cmd_stop_selfd/test_cmd_stop_selfd.lua](../../luaui/Tests/cmd_stop_selfd/test_cmd_stop_selfd.lua)

## CICD
Note: these tests are run as part of GitHub Actions on every PR.

Every night at 02:00 UTC they also run once for each holiday event, on a date in `test_integration_holidays.yml`.

Every night at 03:00 UTC, `test_missions_nightly.yml` smoke-tests each mission in `singleplayer/mission-api-tests`.
It builds the campaign AI itself, and pins and caches the image, and logs against the error baseline on master.
`KNOWN_FAILURES` in `run_test_missions.sh` lists missions using unbuilt features and so must fail with no errors.

## Attack and Set Target regression tests

Use `runtestsheadless target_lists` in the startscript for a focused run.
Check `testlog/results.json` for failures and skips.

- Both engine paths cover manual orders, Stop, queue skipping and rejected targets.
- Engines with synced `RenderUnitDestroyed` and `UnitAttackTargetChanged` also exercise
  compact references, Shift and Space edits, ground orders, Wait and target deletion.
- Busted checks packet sizes, the native command limit and shared-list ownership.

Run `/runscenario attack_target_list_mixed_capabilities` or
`/runscenario attack_shared_set_target_combat` with controller support for
mixed selections or a 1,000-unit combat benchmark. These are manual checks.
