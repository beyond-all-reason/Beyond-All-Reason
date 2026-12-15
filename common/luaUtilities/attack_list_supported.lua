-- Both synced execution and LuaUI need the same engine capabilities.
local callins = Script.GetCallInList()
local deletion = callins.RenderUnitDestroyed
return deletion ~= nil and deletion.unsynced == false and callins.UnitAttackTargetChanged ~= nil
