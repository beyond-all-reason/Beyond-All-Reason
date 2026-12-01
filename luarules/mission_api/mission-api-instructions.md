# Mission API instructions

Read this before you change `luarules/mission_api/`, `luarules/gadgets/api_mission*.lua`,
`singleplayer/`, or `spec/mission_api/`. This file describes how to change the Mission API.
`luarules/mission_api/mission-api-design.md` describes what the Mission API is and how it behaves
for mission authors. The root `AGENTS.md` has the general rules. Missions live in `singleplayer/`,
and test missions in `singleplayer/mission-api-tests/`.

## Loading

- Module and definition files run when they are included, and read `GG['MissionAPI']` at that
  time. A file reads anything that the load sequence registers after it inside a function or in
  `Initialize()`, never at the top level. `api_missions.lua` shows the sequence.
- Loading runs inside `xpcall`, because the gadget handler calls `Initialize()` unprotected. An
  error during loading fails the mission like a validation error and never stops LuaRules.
- The loaders number condition and action types from the files they find, so adding or renaming a
  file changes the numbers. Code compares a type against the `Types` table of its definitions, and
  never stores, sends, or hard-codes a type number.

## Runtime structure

- `GG['MissionAPI']` contains the definitions, the processed mission, the tracking tables, and
  `Modules`. Code reaches shared state through the module that maintains it, never through the
  table directly.
- Pausing goes through `GG.GamePause`, and text for the player goes through the battle log.
- Requests to unsynced code leave synced code as game rules params or `SendToUnsynced` messages.
  The widget that receives a request contains its presentation and its defaults.
- Player input and campaign AI replies return to synced code as Lua rules messages, which
  `RecvLuaMsg` in `api_missions_triggers.lua` receives. A module reads its own messages there.
- Dispatch and batching happen only in a module or in `api_missions_triggers.lua`, never in another
  gadget.
- Code looks up a gadget's `GG` table when it calls the gadget, not when the file loads, because
  specs load every file without those gadgets.
- Behavior that continues over several frames belongs in `GG['MissionAPIActionHelper']`
  (`api_missions_action_helpers.lua`), not in an action.

## Adding a condition type

One file per type in `luarules/mission_api/conditions/`, snake_case, returning one table:

```lua
local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

return {
	type = 'UnitKilled',                                  -- PascalCase, unique, matches the file name
	kind = ConditionKinds.Event,                          -- Event or Metric, see below
	parameters = {
		{ name = 'includeUnit', required = true,  type = ParameterTypes.UnitFilter },
		{ name = 'excludeUnit', required = false, type = ParameterTypes.UnitFilters },
		-- requiresOneOf = { 'a', 'b' },                  -- optional, on the array itself
	},
	callins = {
		UnitDestroyed = function(trigger, triggerID, context, unitID, unitDefID, unitTeam)
			if not context.IsUnitIncluded(unitID, trigger.parameters, unitDefID, unitTeam) then
				return
			end
			context.ActivateTrigger(trigger)
		end,
	},
}
```

- A condition type answers one question that no existing type answers. A type that overlaps an
  existing one becomes a parameter on it, or narrows until the two differ. Do not add a type that
  no mission needs or that only forwards a callin.
- `kind` is required. An event's handler calls `context.ActivateTrigger`, and a metric's handler
  calls `context.EvaluateMetric` with the current value.
- A handler listens to callins that `api_missions_triggers.lua` already dispatches. A new callin
  needs a gadget callin and a `dispatchConditionCallin` line there. The gadget unsubscribes some
  expensive callins unless a loaded trigger needs them, so a condition on one of those extends that
  check.
- Dispatch runs a handler for every trigger of its type and does no filtering. The handler tests
  the callin against its trigger's parameters. An omitted filter matches everything, so a condition
  with optional filters declares `requiresOneOf`.
- A condition about a unit takes `includeUnit` and `excludeUnit` and tests both with
  `context.IsUnitIncluded`. Other units in the event keep their own parameters.
- A condition never runs actions. `context.ActivateTrigger` requests an activation, and the runtime
  decides at the end of the batch whether the trigger's settings allow it. A condition that needs
  the outcome passes an `onTryActivate` callback, records an activation only when it succeeded,
  and handles each reason for a refusal.
- `context` is the only route to shared bookkeeping. Extend `conditionContext` instead of reading
  gadget locals or keeping a copy of the state per trigger. A condition that needs shared counters
  follows `statistics.lua`.
- A condition that stores state handles every callin that can change its result. For units, that
  includes movement, completion, and `MetaUnitAdded` and `MetaUnitRemoved`, which cover death and
  team changes. Test it with `repeating` on and off.
- Prefer a callin to a poll. Without one, poll at a low rate, as `seismic_contacts.lua` does, not
  every frame.
- A handler runs on every callin it listens to. It looks up tables built at load instead of
  scanning them, and does table lookups before engine calls.

## Adding an action type

One file per action group in `luarules/mission_api/actions/<category>/`, returning an array of
definitions (usually one); the category directory is required because `actions_loader` scans one
level deep:

```lua
return {
	{
		type = 'AddMapMarker',
		parameters = {
			{ name = 'markerName', required = true,  type = ParameterTypes.String },
			{ name = 'position',   required = true,  type = ParameterTypes.Position },
			{ name = 'markerType', required = false, type = ParameterTypes.String },
			{ name = 'label',      required = false, type = ParameterTypes.String },
		},
		actionFunction = addMapMarker,
	},
}
```

- Add a parameter to an existing action before you add a new action.
- Behavior that is not specific to missions belongs in `modules/` or in the system responsible for
  it. Code that two action files share belongs in a module under `mission_api/`. Call what a module
  already does instead of copying it.
- The dispatcher passes parameters to `actionFunction` in schema order, trailing optional
  parameters included. The schema order is the function's signature, so reordering, inserting, or
  renaming a parameter breaks the function and every mission that uses it.
- An action receives processed values, such as a team ID for a `TeamName` parameter. Name the
  argument for the processed value (`teamID`), and never convert it again.
- An action uses no random numbers.
- An action can run many times, and mission data does not change once processed, so an action
  copies any part of its parameters before it changes that part.
- Engine calls run callins synchronously. An action that destroys or changes units can cause other
  actions that change the table it iterates, so it iterates a copy, and its comment names that
  re-entry.
- Do not guard against what validation, the loaders, or the engine already guarantee. A dying unit
  keeps a valid ID until the engine removes it, so skip a unit only when the engine call would
  refuse it.
- Mission code gives orders through `Modules.Orders`. These orders do not get the effects that a
  player's client adds from the selection, such as formation moves.

## Adding a parameter type

- Use the types in `parameter_types.lua`, enums included, and add a type only when none fits.
- A value with a unit of measure gets its own type, because a bare `Number` hides its meaning from
  the editor. Positions are `Position`, angles have their own types, time is in seconds, and units
  and teams are the author's names, never IDs.
- Register a validator in `validation/parameter_validators.lua`; a type without one accepts
  anything. The validator checks a value once, and nothing downstream checks it again. A validator
  writes no state.
- Register a processor in `parameter_processing.lua` when the type needs converting, such as team
  names to IDs. A spec that calls `actionFunction` directly passes processed values.
- The editor reads schemas, not validators. Express mutual exclusion with `requiresOneOf` or with
  one parameter that accepts both forms.
- A list of records declares its record fields in a schema file, as `camera_keyframe_schema.lua`
  does.
- `validation/references.lua` reads the schemas to cross-check names and IDs, so a new parameter of
  an existing name type needs no registration there.
- Types and validators are generic. Their names and comments do not mention the action that
  prompted them.
- Parameter names follow the existing ones, take the more general word when two fit, and keep one
  term per concept. Internal IDs are spelled `teamID`, never `teamId`.

## Validation

- A validation error stops the mission. Report an error only when the mission cannot run, and a
  warning otherwise.
- Everything reported while a mission loads goes through `validation/report.lua`. A fault in the
  code stays distinguishable from a fault in the mission.
- The `*_schema.lua` files define what a mission declares. The editor reads them, and
  `validation/sections.lua` validates against them. Keep them in step with the loaders.
- Check against the schemas or the game's definitions, never against a list written into the code,
  and warn only when the author can act on the warning.
- A validator reports on any input, however malformed, so its messages wrap values in `tostring`.

## Comments and naming

`CONTRIBUTING.md` has the general rule; these are the comments review removes most often here.

- Parameters, schema fields, and their comments are phrased for the mission author, by what the
  author gets (`skippable`); mechanism names (`publish`) stay in module code and commit messages.
- New entries go into the existing group in a table or a file, not at the end.
- An annotation types a value, a `---` doc line states a caller's contract, and a `--` comment gives
  a reason; none of them describes what the code does, records a fixed bug, or explains the engine.
- Schemas, `parameter_types.lua`, and `validation/parameter_validators.lua` carry no documentation:
  a note like "can be negative" or `Rectangle: { x1, z1, x2, z2 }` repeats the type and goes stale
  when it changes.
- Do not repeat a log message or restate a repository-wide pattern in a comment, and delete a
  comment the code no longer matches.
- A function that needs a comment to say what it does gets renamed; the name says what it does and
  what it acts on, in the vocabulary of the system it touches.
- Write the direct form: no helper for one table access, no packed parameter table, and no export
  without a caller.

## Testing

- CI skips `spec/mission_api/` on a pull request that changes none of the paths in
  `MISSION_SPEC_INPUTS` (`.github/workflows/test_unit.yml`); the nightly run still covers them, and
  `SPEC_SKIP=mission_api` skips them locally.
- `require("mission_api.spec_helper")` returns `MissionSpecEnv`, which holds the ambient globals the
  modules read at load time; its header says how. Per-test stubs go on the env (`env.Spring`,
  `env.UnitDefs`), and the helper is extended rather than re-stubbed per file.
- `MissionApiBuilder.new():...:Install()` (`spec/builders/mission_api_builder.lua`) builds
  `GG['MissionAPI']` fluently and records module calls under `mock.calls`; use it instead of
  hand-building one, re-`Install()` in `before_each` because the state is global, and keep mission
  terms out of the general builders.
- `require("mission_api.schema_spec_helper")` flattens a definition to
  `{ type = ..., param = "Type!" }` so the whole schema is one `assert.are.same`; every condition and
  action spec asserts its schema this way, which catches a reorder breaking the positional dispatch.
- Test `actionFunction` and `callins.<Name>` directly with a hand-built `trigger` table and a
  `context` stub (`spec/builders/condition_context_builder.lua`); never boot the gadgets.
- Each callin a trigger listens to gets an assertion in `conditions_loader_spec.lua`.
- Each `it` covers one behavior, its description matches its assertions, and a normal case comes
  before any special case.
- A spy records everything it receives, so a reader never has to work out what it dropped.
- A stand-in behaves like the real thing: a fake `VFS.Include` fails the way the real one does, or
  the `xpcall` paths around it go untested.
- A module that a mission depends on being missing is an error, so no spec expects a quiet no-op.
- Test the sizes that break a shape, such as a grid of 2, 3, 5, and 8 units, not only the ones that
  fit it.

## Pull requests

- `Mission API:` is a pull request title prefix, not a commit subject prefix.
- A stacked pull request's description gives its scope and whether it is a refactor, which changes
  no behavior or schema, or a feature.

## Objectives and stages

- `objectives_loader` turns each objective's condition into a condition record that completes the
  objective, so objectives reuse every condition handler. These records use IDs that start with
  `__`, so mission IDs do not.
- Nothing in LuaUI reads `objective.textKey` or `objective.image` yet.

## Difficulty

- The loaders run before difficulties are resolved, so a loader does not consume parameter values.
- A value is per-difficulty when it has a non-nil `difficulties` key, whatever its Lua type.

## Work in flight

- The API is in its version zero, and no released mission depends on it, so a change may break
  compatibility.
- Co-op is declared but not implemented, so do not build on it.
- `TODO` comments mark work in flight. Check with the author before you refactor around one.
