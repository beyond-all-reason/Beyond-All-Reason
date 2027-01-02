# Beyond All Reason - Agent Instructions

Mixed script types: LuaUI widgets, LuaRules gadgets, BOS animation scripts, shaders, RmlUi documents, busted specs.

## Working in This Repository

Assume no prior BAR/Recoil domain knowledge; retrieve before proposing.

Before editing code:

1. Identify the subsystem: LuaUI widget, LuaRules gadget, AI script, shader, or BOS.
2. Identify the execution domain: synced vs unsynced.
3. Read 2-4 nearby files and match their style, naming, and conventions.
4. Reuse canonical constants, options, and helpers instead of redefining them.
5. Make the minimal change first; expand only if required.

Keep patches narrowly scoped and easy to review: leave unrelated lines alone, and move code unchanged when you move
it. Large cross-subsystem refactors need an explicit request. Edit the file you were asked about; do not also update
other copies of it, such as one in a game data folder, unless told to.

## Before You Hand Work Over

CI runs these checks on a pull request. Run the ones your changes touch. The tools are not installed for you, and
other versions than the pinned ones give different results.

| Check | Runs for | Tool and pin | What it scopes | Local command |
| --- | --- | --- | --- | --- |
| `busted` | Every PR | lux-cli 0.54.0 | Whole suite; mission specs only when a mission input changed | `lx --lua-version 5.1 test` |
| `docker compose up (headless)` | Every PR | stock engine | Whole game, headless | `tools/headless_testing/README.md` |
| `stylua` | `.lua` | StyLua 2.5.2 | Only hunks overlapping lines you wrote | `stylua --check --respect-ignores <files>` |
| `emmylua_check` | `.lua` | emmylua 0.24.0 | Whole tree, compared against the base | `emmylua_check -c .emmyrc.json .` |
| `compiled-scripts` | `scripts/` | BARScriptCompiler 1.5 or 1.6 | Every changed `.bos` / `.cob` pair | see Unit Scripts |

- Pull requests do get merged with a red check. That is a maintainer's call; fix what your change causes.
- `busted` in CI runs on the engine's float32 Lua, then again in reverse file order. A stock Lua 5.1 uses doubles, so
  a local pass does not prove a CI pass: compare computed numbers with a tolerance, and run once with
  `SPEC_ORDER=reverse`. With docker, `tools/unit_testing/` runs the suite on the engine's Lua.
- `emmylua_check` has no scoped mode, so read its output against the baseline. A new error blocks anywhere. Warnings
  run on two budgets: fifteen net-new per thousand changed lines, and thirty in total per thousand lines of the files
  you changed. If those files were already over it, they may keep what they had, plus that rate on the lines you add.
- `luacheck` enforces nothing: the Lint workflow is disabled on GitHub. Read `.luacheckrc` as a style record.
- No check covers how a change looks or plays. Verify that in a running game (`/luaui reload` for widgets,
  `/luarules reload` with cheats on for gadgets, compile output for shaders), or say in the handover that you could
  not.

## Keeping These Instructions Current

Instruction files: this one, `.github/RmlUi-instructions.md`, `.github/spec-instructions.md`, and
`luarules/mission_api/mission-api-instructions.md`.
The rules below apply to all of them.

- Update the affected file and section in the same pull request whenever a change alters a convention, tool,
  workflow, directory, or command they describe. A change to a subsystem covered by its own file updates that file,
  not this one.
- Verify a claim before writing it down (run the command, read the config, count the occurrences). Leave out counts
  and line numbers that go stale on their own.
- Delete guidance that no longer matches the repository instead of layering exceptions on top of it.

## Repository Layout Quick Map

- `luaui/` LuaUI widgets and UI code; `luarules/` gadgets (synced and unsynced).
- `luarules/pve/` the spawner that the PvE horde modes share, loaded by `luarules/gadgets/pve_spawner_defense.lua`;
  what only one mode does is in `modes/`. See `luarules/pve/README.md`.
- `luarules/simpleai/` the files of SimpleAI, loaded by `luarules/gadgets/ai_simpleai.lua`.
- `common/` shared Lua helpers.
- `modules/` shared modules (commands, i18n, graphics, lava), and features that keep their own gadgets, widgets, unit
  scripts, and modoptions in one folder with a `manifest.lua`. See `modules/README.md`; `modules/transport/` is one.
- `scripts/` unit animation scripts (`.bos` sources plus compiled `.cob`, and some `.lua`).
- `units/`, `unitbasedefs/`, `weapons/`, `features/`, `gamedata/` definition data.
- `language/<lang>/*.json` translation data; `en` is the only one contributors edit.
- `spec/` busted unit tests; `luaui/Tests/` in-engine tests, run by `tools/headless_testing/`.
- `types/` LuaCATS type stubs; `recoil-lua-library/` engine API definitions (git submodule).

## Widget and Gadget Anatomy

Widgets live in `luaui/Widgets/`, RmlUi widgets in `luaui/RmlWidgets/<name>/`, and gadgets in `luarules/gadgets/`,
unless a module holds them. They open with a typed alias of the handler-injected global, which the EmmyLua analyzer
relies on:

```lua
local widget = widget ---@type Widget -- or: local gadget = gadget ---@type Gadget

function widget:GetInfo()
	return {
		name = "Info",
		desc = "",
		author = "Floris",
		date = "April 2020",
		license = "GNU GPL, v2 or later",
		layer = 1,
		enabled = true,
	}
end
```

- Synced-only gadgets guard at the top: `if not gadgetHandler:IsSyncedCode() then return end`. Gadgets serving both
  domains use the `if gadgetHandler:IsSyncedCode() then ... else ... end` split.
- File names carry a subsystem prefix. Widgets: `gui_`, `cmd_`, `unit_`, `gfx_`, `dbg_`, `api_`, `camera_`, `map_`,
  `snd_`. Gadgets: `unit_`, `game_`, `gfx_`, `cmd_`, `dbg_`, `api_`, `map_`. Match the prefix to the file's role.
- `enabled = false` ships the widget disabled by default; do not flip it unasked.

## Shared Building Blocks

Look here before writing a helper, a UI element, or a renderer.

- `common/tablefunctions.lua`, `stringFunctions.lua`, and `numberfunctions.lua` extend `table`, `string`, and `math`
  in every Lua environment: `table.contains`, `table.ensureTable`, `table.removeFirst`, `string.split`,
  `math.distance2d`, and more.
- `BAR` holds the game's own modules: `BAR.Utilities`, `BAR.I18N`, `BAR.Lava`, `BAR.Debug`. Older code and examples
  put these on `Spring` (`Spring.I18N`, `Spring.Utilities`); those names no longer exist.
- `require("path/to/file")`, without `.lua`, is `VFS.Include` in a form EmmyLua can type; prefer it in new code. Assign
  the result before returning it: `return require("path/to/file")` is an error.
- Drawn UI: `WG.FlowUI` for panels, buttons, and other elements, `WG.fonts` for text, `WG.guishader` for background
  blur, `WG.tooltip` for tooltips.
- Rendering: `gl.LuaShader`, `gl.InstanceVBOTable`, and `gl.R2tHelper` (render to texture), from `modules/graphics/`.

## Cross-Subsystem State

- `WG[...]` is the widget-to-widget table (LuaUI); `GG.*` the gadget-to-gadget table (LuaRules). Expose a small named
  API rather than raw state, and check the entry exists before calling into it.
- Gadget to widget: the widget registers a function with `widgetHandler:RegisterGlobal`, and the unsynced gadget calls
  `Script.LuaUI.Name(...)` after checking `Script.LuaUI("Name")`. Rules params also work for plain values.
- Widget to gadget: `Spring.SendLuaRulesMsg("type:payload")`, which goes over the network and into the replay. The
  synced gadget receives that type with `gadgetHandler:RegisterLuaMsg("type", onMessage)` in `gadget:Initialize`, which
  calls `onMessage(payload, playerID)`; `gadget:RecvLuaMsg` receives only messages of unregistered types. A widget
  cannot call a gadget's functions.
- Widgets persist settings via `widget:GetConfigData()` / `SetConfigData(data)`. Adding a key is safe; renaming or
  repurposing one silently discards existing user config. Never change serialization or persistent shapes silently,
  and say so in the change summary when a behavior change is required.

## Code Comments

- Default to no comment. Add one only when the code cannot say it: a non-obvious reason, an engine quirk or
  workaround, units or coordinate space, or why the obvious alternative is wrong.
- Keep comments to one line where possible. A comment longer than the code it describes is usually a sign the code
  should be clearer instead.
- Describe the code as it is, not how it got there: no "changed", "now", "fixed", "new", or references to the task,
  prompt, or conversation. That history belongs in the commit message and pull request.
- When your change makes an existing comment wrong, update or delete it. Leave unrelated comments alone.

## Lua 5.1

- Lua 5.1 syntax and semantics throughout. The game runs on Recoil, a SpringRTS fork; engine Lua API:
  https://recoilengine.org/docs/lua-api
- Numbers are **float32**. Integers are exact only up to 2^24, and computed values need a tolerance to compare.
- Two compile-time limits per function: **200 locals** and **60 upvalues**. Locals count only while in scope, so a
  `do ... end` block frees them. Upvalues count every outer variable that the function, or any function inside it, uses.
  Group related state into tables or split the function when approaching either.
- Naming: `camelCase` locals, `PascalCase` globals, `ALL_CAPS` constants. Avoid abbreviations (`ID` excepted) and
  single-letter names outside coordinates. Prefer names already used by similar code over inventing new ones.
- Give a magic number a named constant near the top of the file.
- `.lua`, `.rml`, and `.rcss` files must be **UTF-8 without BOM**: a BOM makes Lua fail to parse the file and makes
  RmlUi drop the first rule of a stylesheet.

## Synced Code, Untrusted Input, and Hidden Information

- Synced code must compute the same result on every client. Keep out anything local: the player's own team, camera,
  selection, or config, wall-clock time, and values read from unsynced code. `math.random` is safe in synced code.
- Never iterate a synced table keyed by tables or functions: the order follows memory addresses, and the engine logs a
  warning. String, number, and boolean keys are safe with `pairs`, so sorting them first is not needed.
- Synced code has no `rawget`, `rawset`, `rawequal`, or `collectgarbage`; calling one is an error. Most gadget callins
  run unprotected: an error in one also skips the gadgets after it, and an error in `Initialize` stops LuaRules from
  loading.
- Treat every Lua rules message as hostile, whether it arrives through `gadgetHandler:RegisterLuaMsg` or
  `gadget:RecvLuaMsg(msg, playerID)`: any client can send any message. Only `playerID` comes from the engine. Check
  the sender (`Spring.GetPlayerInfo(playerID, false)` for spectator and team), then the format, the ranges, and
  whether that team owns the units named, before acting.
- Unsynced gadgets can read the whole game state. Before one draws something or passes it to LuaUI, check that the
  local player may see it.
- Do not change networked or game-state semantics unless explicitly requested.

## Performance

- Per-frame callins (render/update) are hot paths. Avoid per-frame table allocations, cache frequent global and API
  lookups in locals, prefer incremental updates over full scans, and keep string processing out of hot loops.
- Reading `UnitDefs`, `WeaponDefs`, and `FeatureDefs` is slow. Copy the fields you need into a table keyed by def ID
  at load. `WeaponDefs` starts at ID 0, which `ipairs` skips.

## OpenGL

- Prefer GL 4.5+ features and modern practice (buffer objects, vertex array objects, shaders); avoid deprecated
  functionality. Target `#version 420` or higher in shaders.
- Use geometry shaders sparingly: they add overhead and are the wrong tool for work a vertex or fragment shader can
  do. Provide a no-geometry-shader fallback path, and test-compile the primary path before relying on the fallback.

## Tooling

```sh
busted --output=plainTerminal                       # the suite, when the .lux tree is already synced
busted spec/common/lib_spline_spec.lua              # single spec file
stylua path/to/file.lua                             # format one file (`lx fmt` reformats the whole codebase)
```

- Run StyLua from the repository root, only on files you touched. `.stylua.toml` sets tabs, 120 columns, CRLF, and
  sorted requires.
- `lux.lock` pins resolved test dependencies and `.emmyrc.json` records their paths; lux rewrites both together, so
  review them as a pair. A stale `.lux/` tree (gitignored) causes a dependency integrity error: delete `.lux/` and
  re-run rather than editing `lux.lock`.
- The headless tests also run without docker, against an engine that an installed BAR client downloaded.
- `.git-blame-ignore-revs` lists bulk formatting and codemod commits; use it when reading history.
- Never commit a changed `recoil-lua-library` pointer; a workflow updates it. Run
  `git restore --staged recoil-lua-library` before you commit.

### Unit Scripts

- A changed `.bos` needs its recompiled `.cob` in the same commit, and so does every script that includes a changed
  `.h`. Never edit a `.cob` by hand.
- The compiler is https://github.com/beyond-all-reason/BARScriptCompiler: `python bos2cob_py3.py path/to/file.bos`.
  `.github/workflows/unit_script_check.yml` lists the accepted versions and the Python packages they need.

## Tests

Read `.github/spec-instructions.md` before adding or changing anything under `spec/`.

- New logic arrives with tests, changed logic has its tests updated, and a bug fix gets a test that fails without it.
  This covers gadgets, widgets, and definitions as well as shared code. Never write pending tests.
- When rendering or engine callins make code hard to test, extract the decision-making part into a testable function
  and cover that. Only genuinely rendering-bound behavior stays manual and in-engine.
- `spec/gamedata/` checks the unit definitions, including that they load.

## Contribution Policy

- Disclose AI-assisted changes in the pull request per `AI_POLICY.md`, and have a human verify them. The PR template
  has an "AI / LLM usage statement" section inside a comment; uncomment it.
- `AI_POLICY.md` also limits what you may produce. Never make art, textures, models, images, video, or audio, not even
  as placeholders. Never write dialogue, lore, codex entries, unit descriptions, marketing text, or translations: ask
  for the text instead. The policy does not name labels, tooltips, or changelog entries, so list the ones you wrote
  when you hand work over, for a person to check.
- One concern per pull request; PRs are squash-merged, so the title must describe the whole change
  (`.github/PULL_REQUEST_GUIDELINES.md`). Keep the description short.
- Fill in the "Test steps" checklist in `.github/PULL_REQUEST_TEMPLATE.md`, and attach before/after media for visible
  changes.
- Player-visible balance and gameplay changes get a `changelog.md` entry under the current `# Month` heading, in the
  style of the entries around it: `- [Unit] 1500 → 1400 health`, with sub-points as nested list items. The file is
  Markdown and is rendered in-game by `gui_changelog_info.lua`. Internal refactors, tooling changes, and differences
  players would not notice do not.
- Style expectations beyond this file live in `CONTRIBUTING.md` (engine-call overhead, correct iterators, no dead
  code, asset licensing).

## Text and Translations

- All user-facing text goes through I18N: `BAR.I18N('ui.example.textname', { insertionvar = 'text' })`, where the
  string holds `%{insertionvar}`. Never hardcode user-facing strings, and never use I18N for internal code or debug
  messages.
- I18N exists in LuaUI and LuaIntro, not in gadgets. A gadget hands the key and its values to a widget.
- Translations live in `language/<lang>/*.json`: `interface.json` for UI strings, plus `commands.json`, `units.json`,
  `features.json`, and `tips.json`. Keys are nested objects, so `ui.topbar.button.quit` maps to
  `{ "ui": { "topbar": { "button": { "quit": ... } } } }`.
- Only add strings to `language/en/`; the community handles other languages through Transifex
  (`language/transifex.yml`).

## Mission API

The data-driven mission runtime has load-order and dispatch conventions of its own. Read
`luarules/mission_api/mission-api-instructions.md` before editing `luarules/mission_api/`,
`luarules/gadgets/api_mission*.lua`, `singleplayer/`, or `spec/mission_api/`.

## RmlUi

Read `.github/RmlUi-instructions.md` before adding or changing anything under `luaui/RmlWidgets/`. In short: the data
model drives the view, never direct DOM calls; use block layout, not nested flex columns; keep the element count low.

- Engine-implemented RmlUi Lua documentation: https://recoilengine.org/docs/lua-api/#RmlUi
- Upstream RmlUi documentation (may be ahead): https://github.com/mikke89/RmlUiDoc/tree/master/pages/rml
