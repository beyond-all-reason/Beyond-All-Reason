# Campaign AI design

This document describes what the campaign AI is and how it behaves for mission authors.
`luarules/mission_api/mission-api-design.md` describes the runtime that sends requests to the AI.

## The system

The author requests behaviors from the campaign AI in a mission, and the AI decides how to carry
them out. The AI also evaluates the game and pursues long-term tasks without a request.

- The author controls units directly to tell the story through the units' actions. The author
  explicitly takes these units from the AI and returns them.
- Write mission concepts, such as squads and base plans, in AngelScript. Write tasks and the
  evaluation of the game state in C++. Set the values that the AI uses in its decisions, such as the
  importance of each unit type, in the JSON definitions.

## Design exclusions

The AI practices only the fundamentals of gameplay: it builds forces, scouts, manages threats, and
conducts raids, attacks, defenses, retreats, and escorts. It does not take on the responsibilities
of other systems.

- **Engine.** The AI reads the game state from the engine whenever it makes a decision. The game
  sends the AI a message about a change only when the engine does not report that change.
- **Game.** The game and the AI communicate only through the relay.
- **Client.** The client selects the campaign AI. The AI does not configure itself.
- **Mission API.** The Mission API runs the mission's objectives and scenario logic and does not
  send them to the AI.

## Requests and responses

- The AI begins, changes, or ends a behavior on request. It responds only when it begins, ends, or
  makes meaningful progress on a behavior.
- The AI ignores a request for something that is already true. It also ignores a request to change
  or end a squad or base plan that does not exist.

## Squads

- A squad is a group of combat units that carries out a requested behavior.
- The AI does not let combat units roam outside a squad.

## Bases

- A base is an area that the author draws for one team. The AI does not infer a base from
  structures, terrain, resources, and so on.
- The author can leave a team without a base, and the AI does not choose a substitute.
- The AI decides where its units go in a base and how far out to defend it.

## Other teams

- The AI identifies players by team, never as "the player".
- The AI can patrol, repair, and resurrect in an ally's base, but it does not reclaim there.
