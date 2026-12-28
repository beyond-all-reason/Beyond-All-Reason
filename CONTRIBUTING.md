# Contributing to Beyond All Reason (BAR)

## Code Style & Standards

### General review

Your code should be clear, correct, and easy to maintain. These guidelines will help you to achieve that result, but the rest is up to you.

### Basic performance pitfalls

You must know the basics of Lua and use effective best practices. We use Lua 5.1, which is not the version used in many other game development corners. You might need to ignore the advice you find across the internet; e.g., advice for Love2D or Roblox.

Also, we use some custom bindings for Lua 5.1 — for security, functionality, and anti-tampering — that you might be discouraged from overusing during code review. You don't need to worry about this up-front.

#### Engine calls

* Each call to the engine (`Spring.CallName()`) has an overhead. Minimize this if possible.
* Minimize the data you pass to and receive from the engine if possible.
  * Especially reduce the number of tables and strings created solely for engine calls.
  * High table and string creation increases garbage collection and heap compaction.
  * Prefer e.g. `GetUnitCurrentCommand` over `GetUnitCommands`.

_Even more Recoil-specific Lua conventions and best practices can be found in the [Recoil wupget guide](https://recoilengine.org/docs/guides/wupget/)._

#### Protected tables

Reading from the “Defs” tables — UnitDefs, WeaponDefs, and FeatureDefs — is more expensive than from an ordinary table. When you would access these frequently, cache the result in a lookup table, instead.

###### Bad code example

```lua
local function getSpeed(unitDefID)
	return UnitDefs[unitDefID].speed -- slow table access
end
```

###### Good code example

```lua
local unitSpeed = {}

for unitDefID, unitDef in ipairs(UnitDefs) do
	unitSpeed[unitDefID] = unitDef.speed -- cached access
end

local function getSpeed(unitDefID)
	return unitSpeed[unitDefID] -- fast table access
end
```

### Lua code practices

#### Iterators and loops

Use the correct iterator to loop over tables. Use `ipairs` for arrays and `pairs` for hash tables (and mixed types). Some performance-sensitive contexts might prefer `for` and/or `next`, instead.

Some of our tables contain sequential integer IDs but also include ID 0 (and/or negatives), so you cannot use `ipairs`, which starts at index 1\. The WeaponDefs table is one example that requires a for loop, e.g. `for weaponDefID = 0, #WeaponDefs do <inner loop> end`.

Reusable code should not be siloed into gadgets and widgets. For example, common math functions and identities can be added to numberfunctions.lua or in rare cases (and when you know what you are doing) directly into the `math` module.

You should prefer common functions, then, over potential shortcuts. For example, prefer `math.hypot` to `math.sqrt` for its numerical stability when you need the hypotenuse.

#### General code style

* Comments must explain reasons, not behavior. What your code does should be self-explanatory from reading the code. We want to know only “why”, not “what”.
* Do not use magic numbers. Constant values should be declared together toward the top of the file and labeled as configurable or not, when non-obvious.
* Prefer tab-indentation over space-indentation.
* Do not avoid newlines in code. Add extra newlines after blocks (loops, if/then statements) to aid future readers and reviewers. You can skip some extra newlines, like between immediately-nested if/elseif/else/then/end statements.
* Do not keep dead code. This includes all dead (unreachable), unused (not called), or removed (commented) code in any file. Delete all code not in active use.
* Do not keep throwaway debug code. Logging invalid or unexpected state is ok, as is debug code gated behind a debug flag.
* Consume all function returns, assigning unused ones to `_`, or to `_name` where the name documents what is being discarded.

#### Lua 5.1 hard limits

Lua 5.1 enforces two hard limits per function (including a file's top-level chunk):

* **200 local variables** — all `local` declarations, loop variables, and parameters count. Exceeding this silently prevents the file from loading or produces `"function at line NNN has more than 200 local variables"`.
* **60 upvalues** — variables captured from enclosing scopes by a closure. Exceeding this is a compile error.

Plan for these limits **before** writing code. To stay under them:

* Group related state into tables instead of separate locals.
* Use `do ... end` blocks to scope temporary locals (they stop counting once the block ends).
* Pass values as arguments instead of capturing upvalues.
* Split large functions into smaller helpers.

#### Variable naming

* Use local variables often and name them using `camelCase`.
* Use globals as necessary and name them using `PascalCase`.
* Constants can be treated as locals or globals or named using `ALL_CAPS`.
* Do not use abbreviations, with notable exceptions like `ID` for “identifier”.
* Do not use mathematical shorthands, with notable exceptions like “x” coordinates.
* Try, as much as possible, not to be unique. Use familiar names from similar code to your own.
* Do not pollute method signatures with "\_" as an excluded argument to call-ins.

### File encoding

All Lua, RML, and RCSS files must be **UTF-8 without BOM**. A BOM (`EF BB BF`) causes Lua to fail to parse and RmlUI to silently ignore the file. Watch out for PowerShell's `Set-Content`/`Out-File`, which default to BOM-prefixed UTF-8.
## Licensing and versioning

Code is licensed under GNU GPL v2 or later (SPDX identifier `GPL-2.0-or-later`); a file may use a more permissive GPL-compatible license if its header says so.

Art and audio are licensed per file. When a pull request adds art or audio, the CLA bot inserts a license choice into the PR description: tick **BAR Project License (CLA)** or **CC-BY-SA 4.0**, then comment `/confirm-license`. Edits and moves of existing assets need no new license. If you submit someone else's work, use the proxy checkbox so the artist can confirm with `/confirm-authorship`. The policy, CLA text and FAQ are in [legal/](legal/); see [LICENSE.md](LICENSE.md) for the overview.

Purchased or stock assets (asset stores, marketplaces, sound libraries) may not be contributed, even if you bought them yourself. Buying an asset gives you a licence to use it, not the right to license it to BAR, so the project cannot accept it under the CLA or CC-BY-SA 4.0. BAR Team B.V. buys such assets directly and keeps them in a separate repository. If you want to recommend adding an asset pack, contact the directors of BAR Team B.V. to coordinate.

Expect your code to be modified. We encourage you to use release versioning and to increment versions when modifying other contributor’s gadgets/widgets. This helps to distinguish the many copies of very-similar code that are sometimes floating around.

## AI Policy

Read the [AI Usage Policy](AI_POLICY.md) before using AI for code, text or any game content. AI-generated media is not accepted.
