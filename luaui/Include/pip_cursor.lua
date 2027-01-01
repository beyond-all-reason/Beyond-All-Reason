-- What the cursor points at through a PIP window. The PIP minimap is one of them: WG.pip_minimap is the same
-- object as WG.pipN.

local spGetGroundHeight = Spring.GetGroundHeight
local spIsUnitAllied = Spring.IsUnitAllied

local mapSizeX = Game.mapSizeX
local mapSizeZ = Game.mapSizeZ
local maxUnits = Game.maxUnits

local pipNames = { "pip0", "pip1", "pip2", "pip3", "pip4" }

---@param mx number
---@param my number
---@return table? pip the API of the PIP under the cursor, nil outside them
---@return number? x nil off the map
---@return number? y
---@return number? z
local function worldPos(mx, my)
	for i = 1, #pipNames do
		local pip = WG[pipNames[i]]
		if pip and pip.ScreenToWorld then
			local x, z = pip.ScreenToWorld(mx, my)
			if x and z then
				if x < 0 or z < 0 or x > mapSizeX or z > mapSizeZ then
					return pip
				end
				return pip, x, spGetGroundHeight(x, z), z
			end
		end
	end
end

---The unit an attack order given there goes to. A PIP orders allied units' ground instead.
---@return integer? unitID
local function enemyAt(pip, x, z)
	local _, targetID = pip.ResolveDefaultCommand(x, z)
	if targetID and targetID < maxUnits and not spIsUnitAllied(targetID) then
		return targetID
	end
end

return { worldPos = worldPos, enemyAt = enemyAt }
