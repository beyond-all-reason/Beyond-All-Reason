# Mission API instructions

Read this file before you change `luarules/mission_api/`, `luarules/gadgets/api_mission*.lua`,
`singleplayer/mission-api-tests/`, or `spec/mission_api/`. This file describes how to change the
Mission API. `luarules/mission_api/mission-api-design.md` describes what the Mission API is and how
it behaves for mission authors. The root `AGENTS.md` and `CONTRIBUTING.md` contain general rules.
Much of the advice below is from prior code review and may save you significant time on rework.

## Reuse before you build

- Before you write code, search for code that already does the job: in `common/`, in `modules/`,
  in the engine, and in the Mission API's modules. Call that code instead of copying it.
- Put code that is not specific to missions in `common/`, in `modules/`, or in the system
  responsible for it. Put code that two action or condition files share in a module under
  `mission_api/`.
- A gadget or widget that also runs outside missions never reads a running mission's state. When a
  mission needs it to behave differently, add a behavior or a public function that makes sense
  without missions, and use that from the Mission API.
- Do not build a second system for something that the engine or another gadget already does, such
  as unit formations or visual effects.
- Define every list and every shared value once, and derive other values from that definition or
  from the game's definitions.
- Do not add a layer, wrapper, or module that does nothing its caller could not do directly.
- Add a new condition type, action type, parameter type, or mechanism only for a mission that uses
  it. A proposal to remove a type or mechanism names its replacement.

## Vocabulary for authors

- Parameters, schema fields, and their comments describe what the mission author sees, such as
  `skippable`. Only module code and commit messages use mechanism names, such as `publish`.
- Use one term for each concept across all files. A rename changes every file, spec, and mission
  that uses the old name.
- Give every name a specific meaning; the names `list`, `thing`, and `byTeam` do not say what they
  identify. When two specific words fit, use the more general word. Write ID suffixes as `ID`, as
  in `teamID`, never `teamId`.
- Declare a set of options as an enum, never as a set of strings, and give every constant a name
  that says what it is.
- Never show the author internals, such as integer values, indexes, or a choice between two
  implementations. Parameters identify units and teams by the author's names, never by IDs.
- Give each parameter one meaning, and give no two parameters the same meaning. Do not add a
  boolean parameter that matters only when another parameter is set.
- Require at least one of several optional parameters with `requiresOneOf`. Express mutual
  exclusion with one parameter that accepts both forms.
- Give a new action the verb that existing actions use for the same operation.

## Loading

- Module and definition files run when the load sequence includes them, and they read
  `GG['MissionAPI']` at that time. A file reads a value that the load sequence registers later
  only inside a function or in `Initialize()`, never at the top level. `api_missions.lua` shows the
  sequence.
- `api_missions.lua` runs the load sequence inside `xpcall`, because the gadget handler calls
  `Initialize()` unprotected. An error during loading fails the mission like a validation error,
  and does not stop LuaRules.
- The loaders number condition and action types in the order that they find the files, so adding
  or renaming a file changes the numbers. Code compares a type against the `Types` table of its
  definitions, and never stores, sends, or hard-codes a type number.
- The loaders run before the difficulty resolution, while a value that varies by difficulty is
  still a table of values, so a loader does not read parameter values. A parameter value varies by
  difficulty when the value is a table with a non-nil `difficulties` field.

## Runtime structure

- `GG['MissionAPI']` contains the definitions, the processed mission, the tracking tables, and
  `Modules`. Code reads and writes shared state through the module that maintains it, never through
  the table directly.
- A module leaves its state consistent after every call. A caller never has to finish an operation
  that it started.
- Modules raise callins, and only `api_missions_triggers.lua` dispatches them.
- An action changes the mission state immediately. A round runs its triggers in a fixed order, which
  `scheduler.lua` describes, so each trigger's actions use the changes of the triggers before it.
  When two triggers set one value, the later trigger's value stays.
- Code looks up a gadget's `GG` table when it calls the gadget, not when the file loads, because
  specs load every file without those gadgets.
- `GG['MissionAPIActionHelper']` (`api_missions_action_helpers.lua`) runs behavior that continues
  over several frames. An action does not.
- Code that reproduces or drives engine behavior matches the engine exactly, in details such as
  which unit is the sensor and which unit is the target, or how the engine tests a build site.
- Code that runs every frame or on every callin looks up tables built at load instead of searching
  lists, does table lookups before engine calls, and batches engine calls.
- A gadget that only missions use removes itself outside a mission.
- `GG.Sight` (`luarules/gadgets/api_sight.lua`) gives `RevealLocation` its sight as a hidden unit
  on the alliance's dummy team. `UnitQuery` and `AreaTracking` leave these units out, so code takes
  its units from them, and passes a callin's `unitDefID` to `IsUnitIncluded`.

## Synced and unsynced code

- Synced code sends requests to unsynced code as game rules params or `SendToUnsynced` messages.
  The receiver is a mission widget or another system's public interface, such as the
  `playerInputLock` param. It decides how to present the request and supplies its default values.
- Gadgets send the player input, and the campaign AI sends replies, to synced code as Lua rules
  messages. `RecvLuaMsg` in `api_missions_triggers.lua` receives these messages and passes each
  message to the module that it addresses.
- Interface timers measure real time in seconds, never game frames, because a player reads at the
  same speed at every game speed.
- The camera is unsynced too. `camera_areas.lua` publishes the shapes of the areas
  `CameraShowsArea` waits for in the `missionCameraAreas` game rules param; the unsynced
  `api_mission_camera_areas.lua` sends a Lua rules message when one comes into or goes out of the
  player's view, and `camera_areas.lua` keeps who has each area in view. Spectators never count.

## Adding a condition type

Each condition type has one file in `luarules/mission_api/conditions/` with a snake_case name, and
the file returns one table:

```lua
local ParameterTypes = GG['MissionAPI'].Modules.ParameterTypes.Types
local ConditionKinds = GG['MissionAPI'].Modules.ConditionKinds

return {
	type = 'UnitKilled',
	kind = ConditionKinds.Event,
	parameters = {
		{ name = 'includeUnit', required = true,  type = ParameterTypes.UnitFilter },
		{ name = 'excludeUnit', required = false, type = ParameterTypes.UnitFilters },
	},
	callins = {
		UnitDestroyed = function(condition, context, unitID, unitDefID, unitTeam)
			if not context.IsUnitIncluded(unitID, condition.parameters, unitDefID, unitTeam) then
				return
			end
			context.ActivateTrigger(condition)
		end,
	},
}
```

- The `type` is a unique PascalCase name that matches the file name. A `requiresOneOf` list goes
  on the `parameters` array itself.
- A new condition type tests a fact that no existing type tests. When a proposed type overlaps an
  existing type, add a parameter to the existing type, or narrow the new type until the two types
  test different facts. Do not add a type that only forwards a callin.
- Every condition type sets `kind` to `ConditionKinds.Event` or `ConditionKinds.Metric`. An event
  condition's handler calls `context.ActivateTrigger`, or one of the variants described below, and a
  metric condition's handler calls `context.EvaluateMetric` with the current value.
- A callin is what the engine, a gadget, or a Mission API module raises, such as `UnitDestroyed`. To
  dispatch a callin is to give it to the handler of every condition that listens for it. An event is
  something that happens, such as the death of one unit. The scheduler numbers events, so that one
  event never meets both a trigger's condition and its prerequisite. Each dispatch is one event,
  unless it runs inside another event. Each unit that enters or leaves an area, or that a poll finds,
  is a separate event.
- A handler listens to callins that `api_missions_triggers.lua` already dispatches. A new callin
  needs a gadget callin and a `dispatchCallin` line in that file. The gadget removes some
  expensive callins unless a loaded condition type needs them. When a new condition type handles
  one of those callins, add the type to the matching check in the gadget's
  `Initialize()`.
- Dispatch runs a handler for every condition of its type, without filtering. The handler
  tests the callin against its parameters. An omitted filter matches every unit, so a condition
  with only optional filters declares `requiresOneOf`.
- A condition about a unit takes `includeUnit` and `excludeUnit` and tests both with
  `context.IsUnitIncluded`. A condition that involves a second unit, such as a transport, gives
  that unit separate parameters, such as `transportDefName`. FIXME
- A condition does not run actions, and reads only its parameters and thresholds, never
  `condition.trigger`. `context.ActivateTrigger` defers an activation, and the next round tests
  whether the trigger's settings and `count` allow it. The first round runs at the end of the frame,
  or immediately while the mission pauses the game.
- A condition that needs the outcome passes an `onTryActivate` callback, which receives whether the
  trigger activated, and runs before the trigger's actions. A condition that stops work once its
  trigger is exhausted asks `context.IsTriggerExhausted(condition)`.
- A condition defers an activation for every callin that matches, because any of them can be
  refused. `context.ActivateTriggerOncePerBuildee` activates the trigger at most once for each
  buildee.
- One event activates at most one trigger in a chain of unmet prerequisites, but different events
  can activate the whole chain in one round. A repeating trigger activates for as many events as it
  can, and the other events meet its prerequisites. Metrics are exempt, because they use a net value
  instead of an event. `prerequisites.lua` tests this.
- A metric in its range whose trigger cannot activate yet is evaluated again in every round, so it
  can activate in the same round as its prerequisite.
- `UnitsEnteredArea` and `UnitsLeftArea` handlers receive one unit in each event, and every trigger
  on the area shares that event.
- A handler that can find several units in one callin, as a poll can, calls
  `context.ActivateTriggerForUnit` for each unit, so one unit can meet a prerequisite for another.
- When one unit can have several events in one poll, as when its progress passes two thresholds, the
  condition passes an `eventKeySuffix` for each event. Conditions of one type that find the same
  event pass the same suffix. The suffix for an area is `AreaTracking.GetCurrentAreaKey`.
- An occurrence that several events or frames share, such as one unit's stay in an area, counts once
  towards `count`, and activates a trigger at most once. The condition passes the same table for it
  to `context.ActivateTriggerForUnit` each time.
- A unit that dies during the frame keeps its names until the frame ends, and a unit that an action
  destroys keeps them only until its callins return. A condition that looks up units by name, or that
  stores unit IDs from an earlier callin, skips a unit unless `Spring.GetUnitIsDead` returns false.
- Conditions read the gadget's state only through `context`, and a module's state through the module.
  Extend `conditionContext` instead of reading gadget locals or storing a copy of the state for each
  condition, and key the state it stores by the condition. A condition that needs shared counters uses
  `statistics.lua`.
- A condition that stores state handles every callin that can change its result. For units, those
  callins include movement, completion, `MetaUnitAdded`, and `MetaUnitRemoved`, which run on death
  and on team changes. Test the condition with `repeating` set to true and to false.
- Prefer a callin to a poll. When no callin reports the change, poll at a low rate, as
  `seismic_contacts.lua` does, not every frame. Poll in `GameFramePost`, which reaches
  conditions after the frame's engine callins. Poll in `GameFrame` only when nothing that the
  condition tests can change during the frame, as in `CameraShowsArea`.
- `objectives_loader` converts each objective's condition into a raw trigger, so a new condition
  type works in objectives without more code. These triggers use IDs that start with `__`, so a
  mission's trigger IDs never start with `__`.
- A condition that can already be true when its trigger becomes valid, as `CameraShowsArea` is while
  its area is in view, asks `context.IsTriggerValid(condition)` before it fires.

## Adding an event

The Mission API raises some events itself, as callins, such as a squad assembling or a player
clicking an interface element.

- Raise an event for a change that the mission does not cause: a player's input, a campaign AI
  decision, or an engine callin.
- An action raises an event when the action has a duration or a latency, and the author has no
  other way to detect when the action ends to within a frame. An action whose duration the author
  sets exactly raises no event when it ends; it simply does not need one.
- The module that performs the change raises the event when the change happens. Never infer the
  event from the change's effects elsewhere, such as inferring the end of a cutscene from the game
  unpausing.
- An event identifies its subject by a name or ID that the author gave and that a condition can
  filter on. A module raises events for a subject without a name or ID only when at most one
  instance of that subject exists at a time, such as the camera.
- Name the event for what the author sees happen, such as `SquadAssembled`, not for the module code
  that produces it.
- `api_missions_triggers.lua` dispatches the event to conditions in the same way as an engine
  callin.

## Adding an action type

Each action file is in a category directory under `luarules/mission_api/actions/`, because
`actions_loader` reads only files one directory below `actions/`. The file returns an array of
action definitions, which usually has one entry:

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
- The action invoker passes parameters to `actionFunction` in schema order, including trailing optional
  parameters. The schema order is the function's signature, so reordering, inserting, or renaming a
  parameter breaks the function and every mission that uses it.
- An action receives processed values, such as a team ID for a `TeamName` parameter. Name the
  argument for the processed value, such as `teamID`, and never convert the value again.
- An action can run many times, and every run reads the same parameter tables, so an action copies
  any part of its parameters before it changes that part.
- Engine calls run callins synchronously. An action that destroys or changes units can cause other
  actions to change the table that the first action iterates, so the first action iterates a copy,
  and a comment on that loop names the re-entry.
- Do not guard against what validation, the loaders, or the engine already guarantee. A dying unit
  has a valid ID until the engine removes it, so an action skips a unit only when the engine call
  would refuse it.
- Mission code gives orders through `Modules.Orders`. These orders do not include the changes that
  a player's client makes from the selection, such as formation moves.

## Adding a parameter type

- Use the types in `parameter_types.lua`, including the enums, and add a type only when no existing
  type fits.
- A value with a unit of measure has a dedicated parameter type, because the editor shows a bare
  `Number` without its unit. Positions use `Position`, angles use `CompassAngle` or `Facing`, and
  times are in seconds. FIXME: Some durations use frames.
- Register a validator in `validation/parameter_validators.lua`; a type without a validator stops
  the mission. The validator checks a value once, and no later code checks the value again. A
  validator writes no state.
- The editor reads parameter types and does not read validation code. Write every rule about a
  parameter's values into the parameter's type.
- Register a processor in `parameter_processing.lua` when an action needs a converted value, such
  as a team ID from a team name. A spec that calls `actionFunction` directly passes processed
  values.
- A parameter type for a list of records declares the record fields in a schema file, as
  `camera_keyframe_schema.lua` does.
- Types and validators are generic. Their names and comments do not mention the action they were
  added for.

## Validation

- A validation error stops the mission. Report an error only when the mission cannot run, and
  report a warning otherwise.
- Code reports every error and warning during loading through `validation/report.lua`. The report
  distinguishes a fault in the code from a fault in the mission. FIXME
- The `*_schema.lua` files define what a mission declares. The editor reads them, and
  `validation/sections.lua` validates against them. Update the schemas whenever a loader changes.
- Validate values against the schemas or the game's definitions, never against a list written into
  the code, and report a warning only when the author can act on it.
- Validate any mission data that can make an action or condition fail. The mission then fails when
  it loads, and actions and conditions do not log that failure during play.
- A validator reports on input of any type, including malformed input, so its messages wrap values
  in `tostring`.

## Code and comments

Review here enforces two rules from `CONTRIBUTING.md` most often: `ipairs` for arrays, and no magic
numbers. Review also expects code to choose between `false` and `nil` on purpose.

- Add a new entry to the existing group in a table or a file, not at the end. Put a callin among the
  callins of its kind, and put a parameter beside the parameters it qualifies.
- An annotation types a value, a `---` doc line states a caller's contract, and a `--` comment gives
  a reason. None of them describes what the code does, records a fixed bug, or explains the engine.
- Schemas, `parameter_types.lua`, and `validation/parameter_validators.lua` contain no
  documentation. A note like "can be negative" or `Rectangle: { x1, z1, x2, z2 }` repeats the type
  and becomes wrong when the type changes.
- Do not repeat a log message or restate a repository-wide pattern in a comment, and delete a
  comment that no longer matches the code.
- Rename a function that needs a comment to say what it does. The name says what the function does
  and what it acts on, in the vocabulary of the system it touches.
- Write the direct form. Do not add a helper for one table access, a packed parameter table, or an
  export without a caller.

## Testing

- `require("mission_api.spec_helper")` returns `MissionSpecEnv`, which contains the ambient globals
  that the modules read at load time; its header explains how. Put per-test stubs on the env
  (`env.Spring`, `env.UnitDefs`), and extend the helper instead of stubbing again in each file.
- `MissionApiBuilder.new():...:Install()` (`spec/builders/mission_api_builder.lua`) builds
  `GG['MissionAPI']` and records module calls under `mock.calls`. Use it instead of building
  `GG['MissionAPI']` by hand, call `Install()` again in `before_each` because the state is global,
  and do not put mission terms in the general builders.
- `require("mission_api.schema_spec_helper")` flattens a definition to
  `{ type = ..., param = "Type!" }`, so one `assert.are.same` covers the whole schema. A condition
  or action spec asserts its schema this way, which catches a reorder of the positional
  parameters. FIXME: schema and other helpers that compare by name cannot catch reordered params.
- Test `actionFunction` and `callins.<Name>` directly with a hand-built `trigger` table and a
  `context` stub (`spec/builders/condition_context_builder.lua`). Only `round_order_spec.lua` and the
  gadgets' specs start a gadget. FIXME
- Test state that several triggers can change in `round_order_spec.lua` too, with one trigger that
  changes the state and another that reads it. A spec that calls the module directly cannot test
  the order in which a round runs its triggers.
- `conditions_loader_spec.lua` asserts each callin that a condition type listens to. FIXME
- A bug fix adds a spec that fails without the fix.
- Each `it` tests one behavior, its description matches its assertions, and a normal case comes
  before any special case.
- A spy records every value it receives, so a reader never has to determine which values it
  dropped.
- A stand-in behaves like the real code. A fake `VFS.Include` fails the way the real one does, or
  the specs never test the `xpcall` paths around it.
- When a module that a mission depends on is missing, the mission fails, so no spec expects a quiet
  no-op.
- Test the sizes at which a shape fails, such as a grid of 2, 3, 5, and 8 units, not only the sizes
  that fit it.
- A test mission in `singleplayer/mission-api-tests/` that checks a behavior declares a variable
  `test.<testID>` for each test, starting value `""`, and writes `"pass"` or `"fail: <reason>"` to
  it. In a game with the `ci_test_run` modoption, `dbg_mission_test_results.lua` writes the results
  to `testlog/results-<mission>.json`, and the nightly run checks them. A test without a verdict
  fails, and a Lua error in a callin or an action gives each test without one an error.

## Pull requests

- `Mission API:` is a pull request title prefix, not a commit subject prefix.
- A pull request changes one thing. A refactor and an unrelated fix go in separate pull requests.
- A stacked pull request's description gives its scope and whether it is a refactor, which changes
  no behavior or schema, or a feature.
- The API is at version zero, and no released mission depends on it, so a change may break
  compatibility. Migrate the missions instead of adding aliases or fallbacks.
- The schemas declare co-op, but the runtime does not implement it, so do not write code that
  depends on co-op.
