local function skip()
	return Spring.GetGameFrame() > 0
end

-- Test whether mexes are able to clear queued buildings by shift-clicking
local mexUnitDefId
local function setup()
	local proxy = Spring.GetTeamRulesParam(Spring.GetMyTeamID(), "pregameQueue_" .. Spring.GetMyPlayerID()) ---@type UnitID?
	assert(proxy and proxy >= 0, "Pregame builder missing")
	Spring.SelectUnitArray({ proxy })
	local builder = UnitDefs[assert(Spring.GetUnitDefID(proxy))]
	local side = builder.name:sub(1, 3)
	mexUnitDefId = UnitDefNames[side .. "mex"].id

	local widget_cmd_extractor_snap = widgetHandler:FindWidget("Extractor Snap (mex/geo)")
	assert(widget_cmd_extractor_snap, "Extractor Snap (mex/geo) widget not found via FindWidget")

	local pregameSelection = widgetHandler:FindWidget("Pregame builder selection")
	assert(pregameSelection, "Pregame builder selection widget not found via FindWidget")

	Spring.GiveOrder(CMD.STOP, {}, 0)
	Spring.SetActiveCommand(0)

	initialCameraState = Spring.GetCameraState()

	Spring.SetCameraState({
		mode = 5,
	})

	-- wait for camera to move
	Test.waitTime(10)
end

local function cleanup()
	Spring.GiveOrder(CMD.STOP, {}, 0)
	Spring.SetActiveCommand(0)

	Spring.SetCameraState(initialCameraState)
end

-- tests both pregame mex snap behavior, as well as basic queue and blueprint handling
local function test()
	local metalSpots = WG.resource_spot_finder.metalSpotsList

	local midX, midZ = Game.mapSizeX / 2, Game.mapSizeZ / 2
	local targetMex = nil
	local targetMexDistance = 1e20
	for i = 1, #metalSpots do
		local distance2 = math.distance2dSquared(midX, midZ, metalSpots[i].x, metalSpots[i].z)
		if distance2 < targetMexDistance then
			targetMexDistance = distance2
			targetMex = metalSpots[i]
		end
	end

	-- Place a mex off of a mex spot - expect mex snap to position it on the spot, as close as possible to cursor position
	Spring.SetActiveCommand(assert(Spring.GetCmdDescIndex(-mexUnitDefId)))
	local activeBlueprint = select(2, Spring.GetActiveCommand())
	assert(activeBlueprint == -mexUnitDefId, "Active blueprint should be the commander’s mex")
	local sx, sy, sz = Spring.WorldToScreenCoords(targetMex.x - 200, targetMex.y, targetMex.z - 200)
	Spring.WarpMouse(sx, sy)

	-- wait for widgets to respond
	Test.waitTime(10)

	-- did it snap?
	assert(
		WG.ExtractorSnap.position ~= nil,
		"ExtractorSnap.position should not be nil after setting mex blueprint and waiting"
	)

	-- did it snap to the closest mex?
	local snapDistance =
		math.distance2d(WG.ExtractorSnap.position.x, WG.ExtractorSnap.position.z, targetMex.x, targetMex.z)
	assert(
		snapDistance < 100,
		string.format("Extractor snap distance %.0f from target mex, expected < 100", snapDistance)
	)

	local snappedPosition = table.copy(WG.ExtractorSnap.position)

	-- queue the mex build
	Script.LuaUI.MousePress(sx, sy, 1)

	-- wait for widgets to respond
	Test.waitTime(10)

	-- move mouse to snapped position
	sx, sy, sz = Spring.WorldToScreenCoords(snappedPosition.x, snappedPosition.y, snappedPosition.z)
	Spring.WarpMouse(sx, sy)

	-- select mex again
	Spring.SetActiveCommand(assert(Spring.GetCmdDescIndex(-mexUnitDefId)))

	-- wait for widgets to respond
	Test.waitTime(10)

	-- mock shift, and mouse press on top of the snapped position
	-- this should clear the queued mex, and not try to snap it to another position
	Test.mock(Spring, "GetModKeyState", function()
		return false, false, false, true
	end)
	if not Script.LuaUI.MousePress(sx, sy, 1) then
		Spring.GiveOrder(-mexUnitDefId, { snappedPosition.x, snappedPosition.y, snappedPosition.z, 0 }, { "shift" })
	end

	-- wait for widgets to respond
	Test.waitTime(10)

	-- clear blueprint
	Spring.SetActiveCommand(0)
	activeBlueprint = select(2, Spring.GetActiveCommand())
	assert(activeBlueprint == nil, "Active blueprint should be nil")

	-- Did the mex get de-queued?
	local buildQueue = WG.pregameQueue.getBuildQueue()
	assert(#buildQueue == 0, "Build queue should be empty")
end

return { skip = skip, setup = setup, test = test, cleanup = cleanup }
