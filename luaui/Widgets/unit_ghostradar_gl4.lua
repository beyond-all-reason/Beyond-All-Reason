local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Ghost Radar GL4",
		desc = "Allows ghosted unit shape below radar blips",
		author = "very_bad_soldier, Floris (GL4)",
		date = "July 21, 2008",
		license = "GNU GPL v2",
		layer = 0,
		enabled = true,
	}
end

-- Localized Spring API for performance
local spGetSpectatingState = Spring.GetSpectatingState

local shapeOpacity = 0.5
local addHeight = 8 -- compensate for unit wobbling underground

-- a ghost faces the way its blip moves, measured over some frames; the radar error alone drifts up to half an elmo per frame
local headingFrames = 10
local headingMinSpeed = 1 -- elmos per frame
local headingEase = 0.2

local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitDirection = Spring.GetUnitDirection
local spGetUnitPosition = Spring.GetUnitPosition
local spGetGameFrame = Spring.GetGameFrame
local spGetGameRulesParam = Spring.GetGameRulesParam
local spGetMyAllyTeamID = Spring.GetMyAllyTeamID
local math_atan2 = math.atan2
local math_abs = math.abs
local pi = math.pi

local unitshapes = {}
local shapeStates = {} -- unitID -> { x, y, z, heading the shape was last drawn with, x, z, frame its heading is measured from }
local lastUpdateFrame
local dots = {} -- unitID -> { unitDefID, teamID, on radar, in LOS, heading }
local _, specFullView = spGetSpectatingState()
local myAllyTeamID = spGetMyAllyTeamID()
local gaiaTeamID = Spring.GetGaiaTeamID()
local dotsHidden = false
local shapeApi ---@type function? WG.DrawUnitShapeGL4 of the instance that issued our shape handles

-- the textures DrawUnitShape GL4 has shape buckets for
---@type table<string, boolean?>
local shapeTextures =
	{ ["arm_color.dds"] = true, ["cor_color.dds"] = true, ["leg_color.dds"] = true, ["legmech_color.dds"] = true }

local includedUnitDefIDs = {}
for unitDefID, unitDef in ipairs(UnitDefs) do
	if unitDef.isBuilding == false and unitDef.isFactory == false then
		local model = unitDef.model -- a new table on every access
		local tex1 = model and model.textures and model.textures.tex1
		if tex1 and shapeTextures[tex1:lower()] then
			includedUnitDefIDs[unitDefID] = true
		end
	end
end

-- a reloaded DrawUnitShape does not know our handles anymore
local function shapeApiValid()
	if shapeApi ~= nil and WG.DrawUnitShapeGL4 == shapeApi then
		return true
	end
	if shapeApi ~= nil then
		shapeApi = nil
		widgetHandler:RemoveWidget()
	end
	return false
end

-- a mission scene hides the radar dots, and the ghosts with them
local function missionHidesDots()
	return spGetGameRulesParam("missionRadarHidden") == 1
end

-- Update runs only while ghosts exist or a scene hides them, the unit callins unless spectating with fullview
local unitCallIns =
	{ "UnitEnteredRadar", "UnitLeftRadar", "UnitEnteredLos", "UnitLeftLos", "UnitCreated", "UnitDestroyed" }
local unitCallInsOn, updateCallInOn = true, true

local function updateCallIns()
	local tracking = not specFullView
	if tracking ~= unitCallInsOn then
		unitCallInsOn = tracking
		for _, name in ipairs(unitCallIns) do
			if tracking then
				widgetHandler:UpdateCallIn(name)
			else
				widgetHandler:RemoveCallIn(name)
			end
		end
	end
	local updating = dotsHidden or next(unitshapes) ~= nil
	if updating ~= updateCallInOn then
		updateCallInOn = updating
		if updating then
			widgetHandler:UpdateCallIn("Update")
		else
			widgetHandler:RemoveCallIn("Update")
		end
	end
end

local function removeUnitShape(unitID)
	local shape = unitshapes[unitID]
	if shape then
		unitshapes[unitID] = nil
		shapeStates[unitID] = nil
		if shapeApiValid() then
			WG.StopDrawUnitShapeGL4(shape)
		end
		updateCallIns()
	end
end

local function addUnitShape(unitID, dot, px, py, pz)
	removeUnitShape(unitID)
	if missionHidesDots() then
		dotsHidden = true
		updateCallIns()
		return
	end
	if not shapeApiValid() then
		return
	end
	local heading = dot[5] or 0
	unitshapes[unitID] = WG.DrawUnitShapeGL4(dot[1], px, py + addHeight, pz, heading, shapeOpacity, dot[2], nil, nil)
	shapeStates[unitID] = { px, py, pz, heading, px, pz, spGetGameFrame() }
	updateCallIns()
end

local function addShapes()
	for unitID, dot in pairs(dots) do
		if not dot[4] and dot[3] then -- not in los but in radar
			local x, y, z = spGetUnitPosition(unitID)
			if x then
				addUnitShape(unitID, dot, x, y, z)
			end
		end
	end
end

-- dots were recorded through the previous view's LOS
function widget:PlayerChanged()
	local _, newFullView = spGetSpectatingState()
	local newAllyTeamID = spGetMyAllyTeamID()
	if newFullView ~= specFullView or newAllyTeamID ~= myAllyTeamID then
		specFullView, myAllyTeamID = newFullView, newAllyTeamID
		for unitID, _ in pairs(unitshapes) do
			removeUnitShape(unitID)
		end
		dots = {}
		updateCallIns()
	end
end

function widget:UnitEnteredRadar(unitID, unitTeam)
	if dots[unitID] then
		dots[unitID][3] = true -- radar
	end
end

function widget:UnitLeftRadar(unitID, unitTeam)
	if dots[unitID] then
		dots[unitID][3] = false -- radar
		--if not dots[unitID][4] then -- not in LOS - forget unit type
		--	dots[unitID][1] = nil		-- unitDefID
		--end
		removeUnitShape(unitID)
	end
end

function widget:UnitEnteredLos(unitID, unitTeam)
	local unitDefID = spGetUnitDefID(unitID)
	if unitDefID and includedUnitDefIDs[unitDefID] and unitTeam ~= gaiaTeamID then -- update unitID info, ID could have been reused already!
		local dx, _, dz = spGetUnitDirection(unitID) -- not readable anymore when it leaves LOS
		dots[unitID] = {
			[1] = unitDefID,
			[2] = unitTeam,
			[3] = true, -- radar
			[4] = true, -- los
			[5] = dx and math_atan2(dx, dz) or 0, -- heading
		}
	else
		dots[unitID] = nil
	end
	removeUnitShape(unitID)
end

function widget:UnitLeftLos(unitID, unitTeam)
	local dot = dots[unitID]
	if dot then
		dot[2] = unitTeam
		dot[4] = false
		if not dot[3] then -- not on radar - forget unit type
			--dots[unitID][1] = nil	-- unitDefID
			removeUnitShape(unitID)
		else
			local x, y, z = spGetUnitPosition(unitID)
			if x then
				addUnitShape(unitID, dot, x, y, z)
			end
		end
	end
end

function widget:UnitCreated(unitID, unitDefID, unitTeam, builderID)
	if dots[unitID] then
		dots[unitID] = nil -- kill the dot info if this unitID gets reused
	end
end

function widget:UnitDestroyed(unitID, unitDefID, teamID, attackerID, attackerDefID, attackerTeamID)
	if dots[unitID] then
		dots[unitID] = nil
		removeUnitShape(unitID)
	end
end

function widget:Initialize()
	shapeApi = WG.DrawUnitShapeGL4
	if shapeApi == nil then
		widgetHandler:RemoveWidget()
		return
	end
	if specFullView then
		dots = {}
	end
	addShapes()
	updateCallIns()
end

function widget:Shutdown()
	if shapeApi ~= nil and WG.DrawUnitShapeGL4 == shapeApi then
		for _, shape in pairs(unitshapes) do
			WG.StopDrawUnitShapeGL4(shape)
		end
	end
end

-- the heading to draw this frame, turning towards the direction the blip has been moving in
local function updateHeading(dot, state, x, z, gameFrame)
	local frames = gameFrame - state[7]
	if frames >= headingFrames then
		local dx, dz = x - state[5], z - state[6]
		local minDistance = frames * headingMinSpeed
		if dx * dx + dz * dz > minDistance * minDistance then
			dot[5] = math_atan2(dx, dz)
		end
		state[5], state[6], state[7] = x, z, gameFrame
	end
	local target = dot[5] or 0
	local turn = (target - state[4] + pi) % (2 * pi) - pi
	if math_abs(turn) < 0.02 then
		return target
	end
	return state[4] + turn * headingEase
end

function widget:Update(dt)
	if not shapeApiValid() then
		return
	end
	-- blip positions only change on sim frames
	local gameFrame = spGetGameFrame()
	if gameFrame == lastUpdateFrame then
		return
	end
	lastUpdateFrame = gameFrame
	if missionHidesDots() then
		dotsHidden = true
		for unitID, _ in pairs(unitshapes) do
			removeUnitShape(unitID)
		end
	elseif dotsHidden then
		dotsHidden = false
		addShapes()
		updateCallIns()
	end
	for unitID, shape in pairs(unitshapes) do
		local x, y, z = spGetUnitPosition(unitID)
		local dot = dots[unitID]
		if not x or not dot then
			dots[unitID] = nil
			removeUnitShape(unitID) -- needs to be done cause we dont know if unit has died
		else
			local state = shapeStates[unitID]
			local heading = updateHeading(dot, state, x, z, gameFrame)
			if x ~= state[1] or y ~= state[2] or z ~= state[3] or heading ~= state[4] then
				WG.DrawUnitShapeGL4(dot[1], x, y + addHeight, z, heading, shapeOpacity, dot[2], 0, 0, shape)
				state[1], state[2], state[3], state[4] = x, y, z, heading
			end
		end
	end
end

local gameover = false
function widget:GameOver()
	gameover = true
end

function widget:GetConfigData()
	return {
		dots = gameover and {} or dots,
	}
end

function widget:SetConfigData(data)
	if Spring.GetGameFrame() > 0 and data.dots ~= nil then
		dots = data.dots
	end
end
