# Campaign AI design

This document describes what the campaign AI is and how it behaves for mission authors.
`luarules/mission_api/mission-api-design.md` describes the runtime that sends requests to the AI.

## The system

The author requests behaviors from the campaign AI in a mission, and the AI decides how to carry
them out. The AI also evaluates the game and pursues long-term tasks without a request.

- Authors control units directly when they need to tell the story through the units' actions.
- The AI provides spontaneity, resistance, and cohesion to the gameplay experience.
- Write mission concepts, such as squads and base plans, in AngelScript. Write tasks and the
  evaluation of the game state in C++. Set the values that the AI uses in its decisions, such as the
  importance of each unit type, in the JSON definitions.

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

## Requests and responses

- The AI begins, changes, or ends a behavior on request. It responds only when it begins, ends, or
  makes meaningful progress on a behavior.
- The AI ignores a request for something that is already true or to update nonexistent references.
- Otherwise, if the AI cannot begin or complete a behavior, it responds that the behavior ended.

## AI states

The author can limit what the AI does in the absence of a request with a list of options:

- **Passive.** The AI does not act.
- **Defensive.** The AI defends and rebuilds.
- **Normal.** The AI also builds its economy and can attack.
- **Aggressive.** The AI also expands outside of its base.

## Squads

- A squad is a group of combat units that carries out a requested behavior.
- The AI does not let a combat unit roam far from its assigned position. The assigned position of a
  unit in a squad is with the squad.

### Unit control

- The AI stops controlling a unit when the author explicitly takes it or when a player on the AI's
  team gives it an order. The AI controls the unit again only after the mission script returns it.
- A unit leaves its squad when the AI stops controlling the unit, and it does not rejoin the squad
  when the author returns it.
- The author can also return combat units by assigning them to a new squad.

## Bases

- A base is where one team builds structures and defends them. It is composed of regions defined
  from the mission script with their own rules for building and defending in and around them.
- The AI never infers base information, e.g. from structures or terrain, including for a player.
- An AI team with no base regions can build anywhere but in an allied team's base regions.

### Other teams

- The AI identifies players by team, never as "the player".
- The AI can patrol, repair, and resurrect in an ally's base, but it does not reclaim there.

## Releases

- The AI ships with engine releases and the relay ships with the game; they need version tolerances.
- Ergo: Give new messages or parameters a new number, and never change what a released number means.
- The AI and the signal relay log any message or parameter that they do not recognize one time each.

## Prior art

- Request behaviors instead of scripting each change from one behavior to another. The changes
  multiply faster than the behaviors. ([Isla, *Halo 3*][halo3])
- The best action for the AI is not always the best one for the player. Control units directly where
  the two differ. ([Van der Beek, *Killzone 2*][killzone])

[halo3]: https://web.cs.wpi.edu/~rich/courses/imgd4000-d09/lectures/halo3.pdf
[killzone]: https://www.guerrilla-games.com/media/News/Files/VUA07_Verweij_Hierarchically-Layered-MP-Bot_System.pdf
