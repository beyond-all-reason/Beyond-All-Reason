# Synced unit death cache

Use `GG.IsUnitDead[unitID]` for full-read synced calls that need the result of
`Spring.GetUnitIsDead(unitID) ~= false`. Both dead and invalid IDs return true.
Restricted `CallAsTeam` contexts and unsynced code need their own visibility-aware queries.

Consumers can acquire the shared table with `table.ensureTable(GG, "IsUnitDead")`
at load time and read it from their call-ins. The provider preserves table identity
on reload. Live carriers are queried directly so cargo callbacks observe carrier
death before its UnitDestroyed event. Reused IDs are invalidated on UnitCreated.
Death and invalid-ID entries expire after 10–20 simulation seconds.
