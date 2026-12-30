# Mission API design

This document describes what the Mission API is and how it behaves for mission authors.
`luarules/mission_api/mission-api-instructions.md` describes how to change it.

## The system

A mission is a Lua table of stages, objectives, triggers, and actions. The runtime that executes a
mission contains no mission-specific code.

- Synced code runs the mission. Unsynced code and widgets display the mission to the player, and
  send player input to synced code as synced messages.
- The runtime does not change authored mission data after it processes the data, with exceptions:
  (i) the runtime recomputes a parameter that reads a variable when the variable changes,
  (ii) actions and objectives enable and disable triggers during play, and
  (iii) presentation details like `hidden` are states rather than recorded facts.
- The author identifies units and features by name, not by ID.

## Design exclusions

The Mission API does not implement responsibilities that belong to other systems.

- **Engine.** The engine synchronizes the game between players, records replays, and saves and
  loads games. The Mission API stores its state in synced Lua and game rules params.
- **Game.** The game code covers most gameplay interactions and simulation events. Expose public
  interfaces from game code to the Mission API and never the other way around.
- **Client.** The client writes each game's start script. The script selects the mission and its
  difficulty, names the teams and alliances, and carries the mission's options and campaign
  variables. The client stores campaign progress and reads the campaign variables from the replay
  when the game ends.
- **Campaign AI.** The campaign AI decides what its team builds and how its squads move, fight, and
  retreat. The Mission API sends the AI the mission's requirements, and the AI decides how to meet
  them.
- **Mission editor.** The mission editor handles authoring: it places positions and areas on the
  map, presents and describes parameters, and writes the mission file. The Mission API provides the
  schemas that the editor reads and validates the missions that the editor writes.

## Editor mode

A mission with `editorMode` set in its missionoptions loads and validates, but does not start. The game
runs, the mission spawns nothing, no trigger activates, and nothing that happens is counted. The game
rules param `missionEditorMode` is 1 meanwhile.

`/luarules editormode off` starts the mission as a new game would. It treats the units already on the
map as its first units. A mission that has started cannot return to editor mode.

Editor mode holds back the mission only. The teams' AIs play, and the game can end by its usual rules,
so a session that removes a team's last unit needs `deathmode=neverend`.

## Triggers

A trigger activates when its condition becomes true and then runs its actions. Each condition type
is an event or a metric.

- An event condition counts occurrences. It can be a simple event (with count=1) or tallied. A
  trigger counts tallied occurrences even while it cannot activate, and activates if possible once
  it is enabled.
- A metric is a quantity that can increase or decrease. The trigger activates when the quantity
  enters the range that the author set.

## Actions

- An action's result depends only on its parameters and the game state. Actions do not use random
  numbers.
- An action with its optional parameters omitted performs its common, safe behavior. An action
  performs behavior that can leave a unit unable to move, or that the author would not expect, only
  when the author sets an optional parameter for that behavior.
- An action can run many times. A trigger lists its actions by ID, so several triggers can share
  one action, and a repeating trigger runs its actions each time it activates. Each run receives
  the parameters that the author wrote, with any variables in them at their current values.

## Objectives and stages

- An objective has a condition of the same kind as a trigger's, or no condition. Actions complete or
  advance an objective that has no condition.
- Each change in an objective's state can activate a trigger that the author names.
- Stages group objectives. A mission with stages has exactly one current stage at a time.
  Completing an objective can change the current stage, and the author can limit a trigger to
  certain stages.

## Difficulty

- The difficulty does not change during a playthrough.
- The author can vary most authored values by difficulty, and the runtime resolves those values
  when the mission loads. The author can also limit a trigger to certain difficulties.

## Architecture decisions

### Unit tracking and filtering

The engine assigns unit IDs during play, so an author cannot use them. An author identifies units in
two ways: by names that the mission gives them, and by filters.

The principle for names is that a name, once given, identifies the same unit for as long as the
unit exists, including through team changes. The principle for filters is that a filter tests a
unit's properties at the moment the filter runs, and that the Mission API has no built-in unit
categories. The author defines every group of units.

- A name can identify many units, and a unit can have many names. The units that a name identifies
  change only when the mission adds or removes them, or when a unit is destroyed.
- A filter is a conjunction of a name, unit types, and a team or alliance. The runtime evaluates a
  filter again each time the condition or action runs.

### Event system

The engine reports changes in the game through callins, one at a time. One change can produce
several callins, and an action can produce more. The engine, not the author, determines the order
of these callins.

The principle is that a mission responds to the state of the game, not to the order of the
callins that reported it. Every condition that receives a callin sees the same game state, and no
action changes that state until every condition has received the callin.

- The runtime dispatches each callin as a batch. Every condition receives the callin first, and the
  activated triggers run their actions afterward.
- Actions can produce further callins and activations. The runtime runs these in later rounds of
  the same batch and bounds the number of rounds, so a cycle of triggers ends.
- A condition on a quantity uses the quantity's value at the start of a round, never a value
  between two actions, because the intermediate values depend on callin order.
- A condition responds to the callins that report the change it tests. When no callin reports that
  change, the condition polls at a low rate instead of every frame, because every poll runs the full
  test whether or not the game changed.

### Mission variables

A mission variable is a named value that the mission declares and changes during play, such as a
counter or a flag. A campaign variable is a mission variable whose value the campaign keeps from
one mission to the next. Variables let an author store state that the game does not record and make
parameters, thresholds, and objective fields depend on that state without writing code.

The principle is that every value that reads a variable equals the variable's current value.
Conditions and actions receive the value, never the reference.

- Any parameter value, or any part of one, can reference a variable. The runtime resolves
  references before it processes parameters.
- When an action writes a variable, the runtime recomputes every value that depends on the
  variable, from the authored value rather than from the previous result. The runtime notifies
  conditions of every write, and evaluates each condition on a variable once per round.
- Conditions read variables, and actions write them. Variables need no other mechanism.
- Thresholds and objective fields are the exception: they read their variables once, when the
  mission starts.

### Validation

A mission is data that an author writes by hand or with the editor, and the author sees mistakes
only in the game's log. Validation checks the whole mission when it loads, before play begins, and
reports every problem it finds at once.

The principle is that the Mission API checks a mission once, completely, before the mission runs,
and that runtime code trusts what validation has checked. An error means the mission cannot run.
A warning means the mission can run but the author probably made a mistake.

- A mission with an error does not run, and the game ends when it starts. A mission with only
  warnings runs.
- Validation checks values against the schemas and the game's unit and feature definitions, never
  against a list written into the Mission API. FIXME: Order options, the Gaia team, etc.
- Validation checks that every name and ID a mission uses is also created somewhere in the mission,
  such as a unit name that an action uses and that a loadout gives.
- Runtime code does not check again what validation guarantees.
- Validation and the mission editor accept and reject missions by the same schemas, so validation
  checks only what the schemas define.

### Callouts

Only synced code changes the state of a mission. Unsynced code, widgets, and the campaign AI carry
out the requests of synced code.

- A callout sends a request from synced code across a boundary. Synced code marshals the request
  and passes no data by reference.
- A callout is one-way, and synced code does not wait for a response. A response returns only as a
  callin with a synced message, so the response is deterministic and the replay records it.
- A callout states what the mission requested. The receiver determines how to carry out the
  request and applies its own defaults, such as the camera widget's.
