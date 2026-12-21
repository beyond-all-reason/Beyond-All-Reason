# Campaign AI design

This document describes what the campaign AI is and how it behaves for mission authors.
`luarules/mission_api/mission-api-design.md` describes the runtime that sends requests to the AI.

## The system

The author requests behaviors from the campaign AI in a mission, and the AI decides how to carry
them out. The AI also evaluates the game and pursues long-term tasks without a request.

- Authors control units directly when they need to tell the story through the units' actions.
- The AI provides spontaneity, resistance, and cohesion to the gameplay experience.
- Write mission concepts, such as mission squads and base plans, in AngelScript. Write tasks and the
  evaluation of the game state in C++. Set the values that the AI uses in its decisions, such as the
  importance of each unit type, in the JSON definitions.
- Same as the mission-api: The AI does not refer to game elements by ID, but by name. The AI
  identifies players by team, never as e.g. "the player".
- Unlike the mission-api: The AI must ingest a hand-crafted, hard-coded list of definitions.

## Design exclusions

The AI practices only the fundamentals of gameplay: it builds an economy and units, scouts, manages
threats, and conducts raids, attacks, defenses, retreats, and escorts. It does not take on the
responsibilities of other systems.

- **Engine.** The AI reads the game state from the engine whenever it makes a decision. The game
  sends the AI a message about a change only when the engine does not report that change.
- **Game.** The game and the AI communicate only through the relay.
- **Client.** The client selects the campaign AI. The AI does not configure itself.
- **Mission API.** The Mission API runs the mission's objectives and scenario logic and does not
  send them to the AI.

## AI states

The author can limit what the AI does in the absence of a request with a list of options:

- **Passive.** The AI does not act.
- **Defensive.** The AI defends and rebuilds.
- **Normal.** The AI also builds its economy and can attack.
- **Aggressive.** The AI also expands outside of its base.

Any specific value set by the mission is not overwritten by AI states or other AI guesswork.

## Unit control

- A unit is only ever in exactly one task.
- The AI stops controlling a unit under any external control by the mission or the player.
- A unit leaves its squad when the AI loses control over it.

### Squads

- A squad is a group of combat units. A mission squad carries out a requested behavior. The AI
  places mobile combat units that are not in a mission squad into AI squads.
- Only the mission or an existing mission squad's recruitment settings add units to a mission
  squad. Only finished, mobile combat units join squads.
- The AI does not let a combat unit roam far from its assigned position. The assigned position of a
  unit in a squad is with the squad.

### Other units

- Non-squad units are given build tasks and support tasks. Bases and expansions (metal clusters)
  form the basis of build orders that are either specific lists or general assignments.
- Factories fulfill recruitment and force generation.
- Other structures are unclear.

### Inference

Inference is a decision that the AI makes from its own evaluation of the game state, such as the
threat in an area, instead of from the values that the mission gives the AI.

- The AI uses inference to search for targets and to update orders for AI squads and non-squad
  units.
- The AI searches for targets and updates orders for a mission squad only from the values that the
  mission gives the squad, such as the squad's position, attack range, and target.
- The AI uses inference for a mission squad only when inference is enabled for that squad, and only
  in limited cases. The AI then uses inference only within the squad's task and never uses inference
  to choose or change that task.

## Bases

- A base is where one team builds structures and defends them. It is composed of regions defined
  from the mission script with their own rules for building and defending in and around them.
- The AI never infers base information, e.g. from structures or terrain, including for a player.
- An AI team with no base regions can build anywhere but in an allied team's base regions.
- The AI can patrol, repair, and resurrect in an ally's base, but it does not reclaim there.

## Requests and responses

- The AI begins, changes, or ends a behavior on request. It responds only when it begins, ends, or
  makes meaningful progress on a behavior.
- The AI ignores a request for something that is already true or to update nonexistent references.
- Otherwise, if the AI cannot begin or complete a behavior, it responds that the behavior ended.

## Architecture decisions

Not all rulings are true in code. The AI remains largely derived from the existing skirmish AIs.

### Code safety

Safety needs are similar between the mission-api and campaign-ai. The mission designers are not programmers.
The tools they use must be built as unrecoverable systems under a safety-critical type approach.

- A loop that can reach a script reads a copy or an index. Work that can trigger itself again, in particular,
  must run in a later update. Plain lookups do not need copies.
- Before a call that runs a callback, erase the record that the callback looks up.
- Keep IDs across updates, never pointers.
- Every type of change and update has exactly one function which every path performing it calls.

### Messaging

The mission-api and campaign-ai communicate to one another via signal relay. They must agree on topic enums,
units of measure, value type (e.g. integer vs float), and protocol for that particular type of request. CI
must enforce what the code itself does not.

- The AI always responds to every request that it does not carry out, including refused tasks, ignored
  settings, dropped units, and failed attempts. It does not log these.
- The AI never handles a request while it is sending a signal. A call to ai.CellRules(message) runs game lua
  which is unaccountable to the campaign-ai's code safety. It logs these.
- The AI determines how to raise signal responses based on task state. A task ends only once so corresponds
  to a single end response. A task that has ended does not accept new parameters or units.

### Bookkeeping over logic

- One field describes a state, rather than requiring logical correction, so that impossible combinations
  cannot be written in the first place. State is never massaged into being correct.
- This does not run counter to the requirement that the campaign-ai code checks against the live engine
  state rather than track state independently.

### Releases

Need to absorb this section into rules on CI, etc.

- The AI ships with engine releases and the relay ships with the game; they need version tolerances.
- Ergo: Give new messages or parameters a new number, and never change what a released number means.
- The AI and the signal relay log any message or parameter that they do not recognize one time each.
