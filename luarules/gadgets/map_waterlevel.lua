--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Map Waterlevel",
		version = "v1",
		desc = "Implements map_waterlevel modoption or enable cheats and do /luarules waterlevel #",
		author = "Doo",
		date = "Nov 2017",
		license = "GNU GPL, v2 or later",
		layer = 999999, --higher layer is loaded last
		enabled = true,
	}
end

local PACKET_HEADER = "$wl$"
local PACKET_HEADER_LENGTH = string.len(PACKET_HEADER)
local PH_B1 = string.byte(PACKET_HEADER, 1)

if gadgetHandler:IsSyncedCode() then
	local waterlevel = Spring.GetModOptions().map_waterlevel

	function adjustFeatureHeight()
		local featuretable = Spring.GetAllFeatures()
		local x, y, z
		for i = 1, #featuretable do
			x, y, z = Spring.GetFeaturePosition(featuretable[i])
			Spring.SetFeaturePosition(featuretable[i], x, y, z, true) -- snaptoground = true
		end
	end

	function adjustWaterlevel()
		-- Spring.SetMapRenderingParams({ voidWater = false})
		Spring.Echo("Map Waterlevel: adjusting water level with: " .. waterlevel)
		Spring.AdjustHeightMap(0, 0, Game.mapSizeX, Game.mapSizeZ, -waterlevel)
		Spring.AdjustOriginalHeightMap(0, 0, Game.mapSizeX, Game.mapSizeZ, -waterlevel)
		Spring.AdjustSmoothMesh(0, 0, Game.mapSizeX, Game.mapSizeZ, -waterlevel)
		adjustFeatureHeight()
	end

	local function clampMapHeight(limit, clampMin)
		local sq = Game.squareSize
		local vertexHeight = VFS.Include("common/vertex_height.lua")
		local groundHeight = vertexHeight(Spring.GetGroundHeight)
		local origHeight = vertexHeight(Spring.GetGroundOrigHeight)

		-- Clamp the live heightmap.
		Spring.SetHeightMapFunc(function()
			for x = 0, Game.mapSizeX, sq do
				for z = 0, Game.mapSizeZ, sq do
					local h = groundHeight(x, z)
					if clampMin then
						if h < limit then
							Spring.SetHeightMap(x, z, limit)
						end
					else
						if h > limit then
							Spring.SetHeightMap(x, z, limit)
						end
					end
				end
			end
		end)

		-- Clamp the original heightmap too, otherwise a later terrain restore
		-- reverts to the pre-clamp baseline (mirrors adjustWaterlevel's
		-- AdjustOriginalHeightMap step).
		Spring.SetOriginalHeightMapFunc(function()
			for x = 0, Game.mapSizeX, sq do
				for z = 0, Game.mapSizeZ, sq do
					local oh = origHeight(x, z)
					if clampMin then
						if oh < limit then
							Spring.SetOriginalHeightMap(x, z, limit)
						end
					else
						if oh > limit then
							Spring.SetOriginalHeightMap(x, z, limit)
						end
					end
				end
			end
		end)

		-- Regenerate the smooth mesh from the new heightmap. Aircraft fly
		-- relative to it, so without this they path into the clamped terrain.
		Spring.RebuildSmoothMesh(0, 0, Game.mapSizeX, Game.mapSizeZ)

		adjustFeatureHeight()
	end

	function gadget:Initialize()
		if Spring.GetGameFrame() == 0 then
			local modOptions = Spring.GetModOptions()
			if modOptions.map_waterlevel ~= 0 then
				waterlevel = modOptions.map_waterlevel

				-- adjust tidal strength if previously not present and applicable
				if
					(modOptions.map_tidal == nil or modOptions.map_tidal == "unchanged")
					and Spring.GetTidal() == 0
					and select(1, Spring.GetGroundExtremes()) > 0
				then
					Spring.SetTidal(15)
				end

				adjustWaterlevel()
			end
		end
	end

	function gadget:GameFrame(gf)
		-- Keeping this in forces feature recreation on frame 0, with a lag spike on init, also destroying all preexisting feature rotations.
		-- adjustFeatureHeight() -- im removing this, this is stupid. B.
		gadgetHandler:RemoveCallIn("GameFrame")
	end

	function gadget:GamePreload()
		if waterlevel ~= 0 then
			adjustFeatureHeight()
		end
	end

	function gadget:RecvLuaMsg(msg, playerID)
		if
			#msg < PACKET_HEADER_LENGTH
			or string.byte(msg, 1) ~= PH_B1
			or string.sub(msg, 1, PACKET_HEADER_LENGTH) ~= PACKET_HEADER
		then
			return
		end

		local accountID = BAR.Utilities.GetAccountID(playerID)
		local authorized = _G.permissions.waterlevel[accountID]

		if not (authorized or Spring.IsCheatingEnabled()) then
			return
		end

		local params = string.split(msg, ":")
		local command = params[2]
		local value = tonumber(params[3])
		if not value then
			Spring.Echo("[Map Waterlevel] Ignoring '" .. tostring(command) .. "': missing or non-numeric value")
			return
		end

		if command == "waterlevel" then
			waterlevel = value
			adjustWaterlevel()
			Spring.Echo("Changed waterlevel: " .. waterlevel)
		elseif command == "clampminheight" then
			clampMapHeight(value, true)
			Spring.Echo("Clamped map min height to: " .. value)
		elseif command == "clampmaxheight" then
			clampMapHeight(value, false)
			Spring.Echo("Clamped map max height to: " .. value)
		end
	end
else -- UNSYNCED
	local myPlayerID = Spring.GetLocalPlayerID()
	local myPlayerName = Spring.GetPlayerInfo(myPlayerID)
	local function isAuthorized()
		local acID = BAR.Utilities.GetAccountID(myPlayerID)
		local perms = SYNCED.permissions.waterlevel
		return perms and (perms[acID] or (myPlayerName and perms[myPlayerName]))
	end

	local function sendCommand(command, words, playerID)
		if not words[1] then
			return
		end
		if (isAuthorized() or Spring.IsCheatingEnabled()) and playerID == myPlayerID then
			Spring.SendLuaRulesMsg(PACKET_HEADER .. ":" .. command .. ":" .. words[1])
		end
	end

	local function waterlevel(cmd, line, words, playerID)
		sendCommand("waterlevel", words, playerID)
	end
	local function clampMinHeight(cmd, line, words, playerID)
		sendCommand("clampminheight", words, playerID)
	end
	local function clampMaxHeight(cmd, line, words, playerID)
		sendCommand("clampmaxheight", words, playerID)
	end

	function gadget:Initialize()
		gadgetHandler:AddChatAction("waterlevel", waterlevel)
		gadgetHandler:AddChatAction("clampminheight", clampMinHeight)
		gadgetHandler:AddChatAction("clampmaxheight", clampMaxHeight)
	end
	function gadget:Shutdown()
		gadgetHandler:RemoveChatAction("waterlevel")
		gadgetHandler:RemoveChatAction("clampminheight")
		gadgetHandler:RemoveChatAction("clampmaxheight")
	end
end
