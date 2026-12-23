TransportAnimator = {}

-- SPRING API LOCALS
local spGetGameFrame = Spring.GetGameFrame
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitRotation = Spring.GetUnitRotation
local spGetUnitPiecePosDir = Spring.GetUnitPiecePosDir
local spSpawnCEG = Spring.SpawnCEG
local spMoveCtrlEnable = Spring.MoveCtrl.Enable
local spMoveCtrlDisable = Spring.MoveCtrl.Disable
local spMoveCtrlSetNoBlocking = Spring.MoveCtrl.SetNoBlocking
local spMoveCtrlSetPosition = Spring.MoveCtrl.SetPosition
local spMoveCtrlSetRotation = Spring.MoveCtrl.SetRotation
local spMoveCtrlSetGunshipMoveTypeData = Spring.MoveCtrl.SetGunshipMoveTypeData
local spUnitAttach = Spring.UnitAttach
local spUnitDetach = Spring.UnitDetach
local spValidUnitID = Spring.ValidUnitID
local spGetUnitIsDead = Spring.GetUnitIsDead
local spGetGroundHeight = Spring.GetGroundHeight
local spGetGroundNormal = Spring.GetGroundNormal
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitRulesParam = Spring.GetUnitRulesParam
local spSetUnitRulesParam = Spring.SetUnitRulesParam
local spSetUnitPhysicalStateBit = Spring.SetUnitPhysicalStateBit
local spPos2BuildPos = Spring.Pos2BuildPos
local spGetUnitCommands = Spring.GetUnitCommands
local spUnitScript = Spring.UnitScript
local spGetCOBScriptID = Spring.GetCOBScriptID
local spCallCOBScript = Spring.CallCOBScript
local spSetUnitBlocking = Spring.SetUnitBlocking
local spGetUnitVelocity = Spring.GetUnitVelocity
local CMD_ATTACK = CMD.ATTACK

-- CONSTANTS
local PI = math.pi
local ALLIED_READ = CargoHandler.ALLIED_READ
local SIG_WATCH = 2 -- signal to stop the WatchBeam thread when cargo state changes
local SIG_LOAD = 4 -- signal to kill all in-flight Load threads (used by ReorganizeAndLoad)
local SIG_UNLOAD = 8

TransportAnimator.SIG_LOAD = SIG_LOAD

-- VARIABLES
local loadTime ---@type number
local cegScaleFactor ---@type number
local cegName ---@type string
local heightOffsetMult ---@type number
local radiusOffsetMult ---@type number
local progress ---@type table<integer, number>
local beamsBySlotID = {}

local cachedFrame = -1
local currentTransporterPosX, currentTransporterPosY, currentTransporterPosZ, currentTransporterRotX, currentTransporterRotY, currentTransporterRotZ

---------------------------------------------------------------------------
-- LOCAL HELPERS
---------------------------------------------------------------------------
-- local function shortAngle(...)              -- Normalize angle to (-pi, pi]
-- local function getTransporterState()        -- Cache and return transporter pos/rot for the current frame
-- local function resetSlot(...)               -- Instantly zero all LUS Move/Turn offsets on a slot piece
-- local function isDead(...)                  -- Returns true if unit is no longer a valid live unit
-- local function callScript(...)              -- Call a function of the passenger's LUS or COB script, if it has it
-- local function callUnitScriptOnLoad(...)    -- Call BeingLoaded/StopMoving on the passenger's unit script
-- local function callUnitScriptOnUnload(...)  -- Call BeingUnloaded/StartMoving on the passenger's unit script

-- @param  a  number  angle in radians (any range)
-- @return    number  angle in (-pi, pi]
local function shortAngle(a)
	a = a % (2 * PI)
	if a > PI then
		a = a - 2 * PI
	end
	return a
end

---@return number posX, number posY, number posZ, number rotX, number rotY, number rotZ
local function getTransporterState()
	local f = spGetGameFrame()
	if f ~= cachedFrame then
		currentTransporterPosX, currentTransporterPosY, currentTransporterPosZ = spGetUnitPosition(transporterID)
		currentTransporterRotX, currentTransporterRotY, currentTransporterRotZ = spGetUnitRotation(transporterID)
		cachedFrame = f
	end
	---@cast currentTransporterPosX -?
	---@cast currentTransporterPosY -?
	---@cast currentTransporterPosZ -?
	---@cast currentTransporterRotX -?
	---@cast currentTransporterRotY -?
	---@cast currentTransporterRotZ -?
	return currentTransporterPosX,
		currentTransporterPosY,
		currentTransporterPosZ,
		currentTransporterRotX,
		currentTransporterRotY,
		currentTransporterRotZ
end

-- @param slotID  number  LUS piece ID of the cargo slot
local function resetSlot(slotID)
	Move(slotID, 1, 0)
	Move(slotID, 2, 0)
	Move(slotID, 3, 0)
	Turn(slotID, 1, 0)
	Turn(slotID, 2, 0)
	Turn(slotID, 3, 0)
end

-- @param  id  number  unitID
-- @return     boolean
local function isDead(id)
	return not spValidUnitID(id) or spGetUnitIsDead(id)
end

-- @param  id    number  unitID
-- @param  name  string  script function name
-- @return       boolean  true if the script has it
local function callScript(id, name)
	local lusEnv = spUnitScript.GetScriptEnv(id)
	if lusEnv and lusEnv["script"] then
		local fn = lusEnv["script"][name] ---@type function?
		if fn then
			spUnitScript.CallAsUnit(id, fn)
			return true
		end
		return false
	end
	local cobFuncID = spGetCOBScriptID(id, name)
	if cobFuncID then
		spCallCOBScript(id, cobFuncID, 1)
		return true
	end
	return false
end

-- @param id  number  unitID of the passenger being loaded
local function callUnitScriptOnLoad(id)
	if not callScript(id, "BeingLoaded") then
		callScript(id, "StopMoving")
	end
end

-- a landed unit that stays put to shoot never gets StopMoving: take it out of its walk
-- @param id  number  unitID of the passenger set down
local function stopIfStanding(id)
	Sleep(500)
	if isDead(id) or (select(4, spGetUnitVelocity(id)) or 0) > 0.1 then
		return
	end
	local Q = spGetUnitCommands(id, 1)
	if Q[1] and Q[1].id ~= CMD_ATTACK then
		return
	end
	callScript(id, "StopMoving")
end

-- @param id  number  unitID of the passenger being unloaded
local function callUnitScriptOnUnload(id)
	if callScript(id, "BeingUnloaded") then
		return
	end
	-- only with an order queued, so other scripts (a building set down) are not interrupted
	local Q = spGetUnitCommands(id, 1)
	if Q[1] and callScript(id, "StartMoving") then
		StartThread(stopIfStanding, id)
	end
end

---------------------------------------------------------------------------
-- MODULE FUNCTIONS
---------------------------------------------------------------------------
-- function TransportAnimator.Init(...)      -- Cache loadTime, CEG params, easing curve and beam piece IDs from unitDef and setup
-- function TransportAnimator.HasCargo(...)  -- Toggle dontLand flag and start/stop the WatchBeams CEG thread
-- function TransportAnimator.StopAnimations() -- Stop load, unload and beam threads on carrier destruction
-- function TransportAnimator.Snap(...)      -- Instantly position slot at carry height; used on save/load restore
-- function TransportAnimator.WatchBeams()   -- Per-frame coroutine: spawn tractor-beam CEGs between beam pieces and passengers
-- function TransportAnimator.Load(...)      -- Coroutine: animate a passenger from the ground into its slot via MoveCtrl
-- function TransportAnimator.Unload(...)    -- Coroutine: animate a passenger from its slot back to the ground

-- @param setup  table  cargo config from loadPadDefs.lua
function TransportAnimator.Init(setup)
	loadTime = tonumber(UnitDefs[unitDefID].customParams.loadtime) ---@as number
	cegScaleFactor = 1.0
	cegName = UnitDefs[unitDefID].customParams.transportcegname or "tractorbeam"
	heightOffsetMult = cegName == "armada_ion" and 1
		or cegName == "cortex_grapple" and 0.5
		or cegName == "legion_grav_distort" and 0.2
		or 1
	radiusOffsetMult = cegName == "armada_ion" and 0
		or cegName == "cortex_grapple" and 0.85
		or cegName == "legion_grav_distort" and 0
		or 1

	progress = GG.TransportAPI.precomputedProgress[unitDefID]

	-- slot N_link_X_Z_WxH hangs from beam_(X+2i)_(Z+2j) for i < W, j < H
	for _, slot in ipairs(setup.slots) do
		local x, z, w, h = slot.name:match("_link_(%d+)_(%d+)_(%d+)x(%d+)$")
		local beams = {}
		for i = 0, w - 1 do
			for j = 0, h - 1 do
				beams[#beams + 1] = piece("beam_" .. (x + 2 * i) .. "_" .. (z + 2 * j))
			end
		end
		beamsBySlotID[piece(slot.name)] = beams
	end
end

-- @param hasCargo  boolean  true when at least one passenger is registered
function TransportAnimator.HasCargo(hasCargo)
	Signal(SIG_WATCH)
	spMoveCtrlSetGunshipMoveTypeData(transporterID, "dontLand", hasCargo)
	if hasCargo then
		StartThread(TransportAnimator.WatchBeams)
	end
end

function TransportAnimator.StopAnimations()
	Signal(SIG_WATCH + SIG_LOAD + SIG_UNLOAD)
end

-- @param passengerData  table  passenger entry from cargo.passengers
function TransportAnimator.Snap(passengerData)
	passengerData.beamPieces = beamsBySlotID[passengerData.slotID]
	Move(passengerData.slotID, 1, 0)
	Move(passengerData.slotID, 2, -passengerData.height)
	Move(passengerData.slotID, 3, 0)
	Turn(passengerData.slotID, 1, 0)
	Turn(passengerData.slotID, 2, 0)
	Turn(passengerData.slotID, 3, 0)
end

function TransportAnimator.WatchBeams()
	SetSignalMask(SIG_WATCH)
	-- reusable local vars to avoid allocations in this hot loop
	local beamPieceX, beamPieceY, beamPieceZ
	local cegTopX, cegTopY, cegTopZ, cegDX, cegDY, cegDZ, cegLen, cegSpawnX, cegSpawnY, cegSpawnZ
	while true do
		for passengerID, passengerData in pairs(cargo.passengers) do
			if passengerData.beamPieces then
				if not passengerData.cachedPosX then
					passengerData.cachedPosX, passengerData.cachedPosY, passengerData.cachedPosZ =
						spGetUnitPosition(passengerID)
				end
				for _, beamPiece in ipairs(passengerData.beamPieces) do
					beamPieceX, beamPieceY, beamPieceZ = spGetUnitPiecePosDir(transporterID, beamPiece)
					---@cast beamPieceX -?
					if passengerData.cachedPosX then
						-- loading or unloading: beam originates from the unit surface toward the beam piece,
						-- offset by radius from the top-center so multi-beam pieces spread around the unit
						cegTopX = passengerData.cachedPosX
						cegTopY = passengerData.cachedPosY + passengerData.height * heightOffsetMult
						cegTopZ = passengerData.cachedPosZ
						cegDX = beamPieceX - cegTopX
						cegDY = beamPieceY - cegTopY
						cegDZ = beamPieceZ - cegTopZ
						cegLen = math.sqrt(cegDX * cegDX + cegDY * cegDY + cegDZ * cegDZ)
						if cegLen > 0.01 then
							cegSpawnX = cegTopX + cegDX * passengerData.radius * radiusOffsetMult / cegLen
							cegSpawnY = cegTopY + cegDY * passengerData.radius * radiusOffsetMult / cegLen
							cegSpawnZ = cegTopZ + cegDZ * passengerData.radius * radiusOffsetMult / cegLen
						else
							cegSpawnX, cegSpawnY, cegSpawnZ = cegTopX, cegTopY, cegTopZ
						end
						spSpawnCEG(
							cegName,
							cegSpawnX,
							cegSpawnY,
							cegSpawnZ,
							beamPieceX - cegSpawnX,
							beamPieceY - cegSpawnY,
							beamPieceZ - cegSpawnZ,
							cegScaleFactor,
							0
						)
					end
				end
				passengerData.cachedPosX, passengerData.cachedPosY, passengerData.cachedPosZ = nil, nil, nil
			end
		end
		Sleep(66)
	end
end

---------------------------------------------------------------------------
-- script functions
---------------------------------------------------------------------------

-- @param passengerData  table    passenger entry from cargo.passengers
-- @param doAnim         boolean  if false, skip the tween and attach instantly  (default: true)
function TransportAnimator.Load(passengerData, doAnim)
	SetSignalMask(TransportAnimator.SIG_LOAD)
	passengerData.beamPieces = beamsBySlotID[passengerData.slotID]
	TransportAPI.DisablePassenger(passengerData.id)
	CargoHandler.BeginLoading(cargo)
	spSetUnitRulesParam(passengerData.id, "inLoadAnim", transporterID, ALLIED_READ)

	local passengerPosX, passengerPosY, passengerPosZ = spGetUnitPosition(passengerData.id)
	---@cast passengerPosX -?
	local passengerRotX, passengerRotY, passengerRotZ = spGetUnitRotation(passengerData.id)
	callUnitScriptOnLoad(passengerData.id)

	-- slot stays at rest position throughout; passenger moves up to meet it
	resetSlot(passengerData.slotID)
	Move(passengerData.slotID, 2, -passengerData.height)

	local count = CargoHandler.Register(passengerData.id, passengerData, cargo, CargoHandler.LOADING)
	if count == 1 then
		TransportAnimator.HasCargo(true)
	end

	local aborted = false
	-- reusable local vars to avoid allocations in this hot loop
	local newPassengerPosX, newPassengerPosY, newPassengerPosZ
	local newPassengerRotX, newPassengerRotY, newPassengerRotZ
	local normalizedProgress
	local slotPosX, slotPosY, slotPosZ
	local transporterRotX, transporterRotY, transporterRotZ

	if doAnim ~= false then
		spMoveCtrlEnable(passengerData.id)
		for frame = 0, loadTime - 1 do
			normalizedProgress = progress[frame]
			passengerData.animProgress = normalizedProgress

			slotPosX, slotPosY, slotPosZ = spGetUnitPiecePosDir(transporterID, passengerData.slotID)
			---@cast slotPosX -?
			_, _, _, transporterRotX, transporterRotY, transporterRotZ = getTransporterState()

			newPassengerPosX = (1 - normalizedProgress) * passengerPosX + normalizedProgress * slotPosX
			newPassengerPosY = (1 - normalizedProgress) * passengerPosY + normalizedProgress * slotPosY
			newPassengerPosZ = (1 - normalizedProgress) * passengerPosZ + normalizedProgress * slotPosZ

			newPassengerRotX = passengerRotX + normalizedProgress * shortAngle(transporterRotX - passengerRotX)
			newPassengerRotY = passengerRotY + normalizedProgress * shortAngle(transporterRotY - passengerRotY)
			newPassengerRotZ = passengerRotZ + normalizedProgress * shortAngle(transporterRotZ - passengerRotZ)

			spMoveCtrlSetPosition(passengerData.id, newPassengerPosX, newPassengerPosY, newPassengerPosZ)
			spMoveCtrlSetRotation(passengerData.id, newPassengerRotX, newPassengerRotY, newPassengerRotZ)

			passengerData.cachedPosX, passengerData.cachedPosY, passengerData.cachedPosZ =
				newPassengerPosX, newPassengerPosY, newPassengerPosZ

			Sleep(33)
			if isDead(passengerData.id) or spGetUnitRulesParam(passengerData.id, "inLoadAnim") ~= transporterID then
				aborted = true
				break
			end
		end
		passengerData.cachedPosX = nil
		passengerData.cachedPosY = nil
		passengerData.cachedPosZ = nil
		if not aborted then
			---@type table
			local passengerDef = UnitDefs[spGetUnitDefID(passengerData.id)]
			if passengerDef.isBuilding and passengerDef.levelGround then
				-- Keep the beam pointed at the cargo slot during attachment.
				passengerData.cachedPosX, passengerData.cachedPosY, passengerData.cachedPosZ =
					spGetUnitPiecePosDir(transporterID, passengerData.slotID)

				-- UnitAttach restores the ground at the building's position, so move it back to its original foundation.
				spMoveCtrlSetPosition(passengerData.id, passengerPosX, passengerPosY, passengerPosZ)
			end
		end
		spMoveCtrlDisable(passengerData.id)
	end

	if not aborted then
		passengerData.animProgress = 1
		spUnitAttach(transporterID, passengerData.id, passengerData.slotID)
		CargoHandler.SetCargoState(passengerData, CargoHandler.CARRIED, cargo)
		spSetUnitBlocking(passengerData.id, nil, nil, false, false) -- should not collide with projectiles or ray segments while attached
	else
		passengerData.animProgress = nil
		local remainingCargoCount = CargoHandler.Unregister(passengerData.id, cargo)
		if remainingCargoCount == 0 then
			TransportAnimator.HasCargo(false)
		end
	end
	TransportAPI.EnablePassenger(passengerData.id)

	spSetUnitRulesParam(passengerData.id, "inLoadAnim", 0, ALLIED_READ)
	CargoHandler.EndLoading(cargo)
end

-- @param passengerData  table    passenger entry from cargo.passengers
-- @param goalPosX       number   world-space X of the drop point
-- @param goalPosY       number   world-space Y hint (actual Y is clamped to ground height)
-- @param goalPosZ       number   world-space Z of the drop point
-- @param doAnim         boolean  if false, detach in-place only  (default: true)
-- @param exact          boolean  set down on the goal itself, not at the slot's offset
-- @param facing         number   build facing of a building set down exactly
function TransportAnimator.Unload(passengerData, goalPosX, goalPosY, goalPosZ, doAnim, exact, facing)
	SetSignalMask(SIG_UNLOAD)
	if passengerData.unloading then
		return
	end
	TransportAPI.DisablePassenger(passengerData.id)
	passengerData.unloading = true
	CargoHandler.SetCargoState(passengerData, CargoHandler.UNLOADING, cargo)
	CargoHandler.BeginUnloading(cargo)
	spUnitDetach(passengerData.id)
	spSetUnitBlocking(passengerData.id, nil, nil, true, true) -- restore upon starting the detach process

	if doAnim ~= false then
		spSetUnitRulesParam(passengerData.id, "inUnloadAnim", 1, ALLIED_READ)
		local slotPosX, slotPosY, slotPosZ = spGetUnitPiecePosDir(transporterID, passengerData.slotID)
		---@cast slotPosX -?
		local transporterPosX, _, transporterPosZ, startTransporterRotX, startTransporterRotY, startTransporterRotZ =
			getTransporterState()
		if not exact then
			goalPosX, goalPosZ = goalPosX + (slotPosX - transporterPosX), goalPosZ + (slotPosZ - transporterPosZ)
		end
		goalPosY = math.max(0, spGetGroundHeight(goalPosX, goalPosZ))
		local passengerDefID = spGetUnitDefID(passengerData.id)
		local startRotX, startRotY, startRotZ = spGetUnitRotation(passengerData.id)
		local goalRotX, goalRotY, goalRotZ
		if UnitDefs[passengerDefID] and UnitDefs[passengerDefID].speed == 0 then
			if facing then
				goalRotY = -facing * (PI / 2) -- build facing 1 (east) is yaw -pi/2
			else
				goalRotY = math.floor(startRotY / (PI / 2) + 0.5) * (PI / 2) -- cardinal facing
			end
			local buildFacing = facing or (-math.floor(goalRotY / (PI / 2) + 0.5)) % 4
			---@cast passengerDefID -?
			goalPosX, goalPosY, goalPosZ = spPos2BuildPos(passengerDefID, goalPosX, goalPosY, goalPosZ, buildFacing) -- always align buildings on build grid
			TransportAPI.ReserveUnloadFootprint(passengerData.id, transporterID, goalPosX, goalPosZ, buildFacing)
		end

		if UnitDefs[passengerDefID] and UnitDefs[passengerDefID].upright then
			goalRotX, goalRotY, goalRotZ = 0, (goalRotY or startRotY), 0
		else
			local normalX, normalY, normalZ = spGetGroundNormal(goalPosX, goalPosZ)
			goalRotX, goalRotY, goalRotZ = math.atan2(-normalZ, normalY), startRotY, math.atan2(normalX, normalY)
		end

		spMoveCtrlEnable(passengerData.id) -- unlike Load(), Unload moves the unit via movectrl after detaching
		if UnitDefs[passengerDefID].isImmobile then
			spMoveCtrlSetNoBlocking(passengerData.id, true)
		end

		local aborted = false
		-- reusable local vars to avoid allocations in this hot loop
		local newPassengerPosX, newPassengerPosY, newPassengerPosZ
		local newPassengerRotX, newPassengerRotY, newPassengerRotZ
		local normalizedProgress
		local transporterRotX, transporterRotY, transporterRotZ
		-- the same curve, played faster
		local ownTime = tonumber(UnitDefs[unitDefID].customParams.unloadtime) or loadTime
		local unloadTime = math.max(1, math.floor(ownTime * TransportAPI.LiveSetting("unloadTime", 1) + 0.5))
		for frame = 0, unloadTime - 1 do
			normalizedProgress = progress[math.floor(frame * loadTime / unloadTime)]

			passengerData.animProgress = 1 - normalizedProgress -- keep track of our progress for Killed() script

			---@diagnostic disable-next-line: assign-type-mismatch
			slotPosX, slotPosY, slotPosZ = spGetUnitPiecePosDir(transporterID, passengerData.slotID)
			---@cast slotPosX -?
			_, _, _, transporterRotX, transporterRotY, transporterRotZ = getTransporterState()

			newPassengerPosX, newPassengerPosY, newPassengerPosZ =
				normalizedProgress * goalPosX + (1 - normalizedProgress) * slotPosX,
				normalizedProgress * goalPosY + (1 - normalizedProgress) * slotPosY,
				normalizedProgress * goalPosZ + (1 - normalizedProgress) * slotPosZ

			newPassengerRotX, newPassengerRotY, newPassengerRotZ =
				goalRotX * normalizedProgress
					+ (startRotX + shortAngle(transporterRotX - startTransporterRotX)) * (1 - normalizedProgress),
				goalRotY * normalizedProgress
					+ (startRotY + shortAngle(transporterRotY - startTransporterRotY)) * (1 - normalizedProgress),
				goalRotZ * normalizedProgress
					+ (startRotZ + shortAngle(transporterRotZ - startTransporterRotZ)) * (1 - normalizedProgress)

			spMoveCtrlSetPosition(passengerData.id, newPassengerPosX, newPassengerPosY, newPassengerPosZ)
			spMoveCtrlSetRotation(passengerData.id, newPassengerRotX, newPassengerRotY, newPassengerRotZ)

			passengerData.cachedPosX, passengerData.cachedPosY, passengerData.cachedPosZ =
				newPassengerPosX, newPassengerPosY, newPassengerPosZ

			Sleep(33)
			if isDead(passengerData.id) or spGetUnitRulesParam(passengerData.id, "inUnloadAnim") ~= 1 then
				aborted = true
				break
			end
		end
		passengerData.cachedPosX = nil
		passengerData.cachedPosY = nil
		passengerData.cachedPosZ = nil -- invalidate cache

		if not aborted then -- unload anim completed, ensure unit is at final position/rotation
			local groundHeight = spGetGroundHeight(goalPosX, goalPosZ)
			spMoveCtrlSetPosition(passengerData.id, goalPosX, math.max(0, groundHeight), goalPosZ)
			spMoveCtrlSetRotation(passengerData.id, goalRotX, goalRotY, goalRotZ)
			spMoveCtrlDisable(passengerData.id)
			if UnitDefs[passengerDefID].isImmobile then
				-- Disabling MoveCtrl removes blocking; static units do not restore it themselves.
				spSetUnitBlocking(passengerData.id, true)
			end
			TransportAPI.ReleaseUnloadFootprint(passengerData.id)
			if groundHeight < 0 then
				-- FLYING | SKIDDING lands and clears itself in the engine's skid code; FALLING (the parachute state)
				-- only clears once the unit is below its ground height, which a hover set down on the surface never is
				spSetUnitPhysicalStateBit(passengerData.id, 128 + 512)
			end
			callUnitScriptOnUnload(passengerData.id)
		end
	end

	TransportAPI.ReleaseUnloadFootprint(passengerData.id)
	resetSlot(passengerData.slotID)
	local count = CargoHandler.Unregister(passengerData.id, cargo)
	spSetUnitRulesParam(passengerData.id, "inUnloadAnim", 0, ALLIED_READ)
	TransportAPI.EnablePassenger(passengerData.id)
	if count == 0 then
		TransportAnimator.HasCargo(false)
	end
	CargoHandler.EndUnloading(cargo)
end
