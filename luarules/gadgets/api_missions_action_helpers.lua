local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Mission API Actions Helper",
		desc = "Executes Mission API actions which cannot be completely done within the actions currently.",
		date = "2026",
		layer = 1, -- after api_missions.lua sets inMission
		enabled = true, -- auto disables
	}
end

local SYNC_ACTION_SKIPPABLE = "MissionCutsceneSkippable"
local MESSAGE_SKIP_CUTSCENE = "MissionSkipCutscene"

if not gadgetHandler:IsSyncedCode() then
	local KEY_ESCAPE = Spring.GetKeyCode("esc")

	local cutsceneSkippable = false

	local function setCutsceneSkippable(_, skippable)
		cutsceneSkippable = skippable
	end

	function gadget:KeyPress(key, mods, isRepeat)
		if cutsceneSkippable and key == KEY_ESCAPE and not Spring.GetSpectatingState() then
			if not isRepeat then
				Spring.SendLuaRulesMsg(MESSAGE_SKIP_CUTSCENE)
			end
			return true
		end
	end

	function gadget:Initialize()
		if not Spring.GetGameRulesParam("inMission") then
			gadgetHandler:RemoveGadget()
			return
		end
		gadgetHandler:AddSyncAction(SYNC_ACTION_SKIPPABLE, setCutsceneSkippable)
	end

	function gadget:Shutdown()
		gadgetHandler:RemoveSyncAction(SYNC_ACTION_SKIPPABLE)
	end

	return -- end unsynced
end

local spGetTeamInfo = Spring.GetTeamInfo
local spGetTeamResources = Spring.GetTeamResources
local spAddTeamResource = Spring.AddTeamResource
local spUseTeamResource = Spring.UseTeamResource

GG.MissionAPIActionHelper = {}

local incomeUpdateFrames = math.round(0.5 * Game.gameSpeed, 0)
local incomeReportFrames = Game.gameSpeed

local resourceIncome = {
	active = false --[[@as boolean]],
	minimum = { metal = {}, energy = {} },
	rate = { metal = {}, energy = {} },
}

local function setMinimumIncome(teamID, resource, amount)
	local data = resourceIncome.minimum[resource][teamID]
	if data ~= nil then
		data.minimum = amount
	else
		resourceIncome.minimum[resource][teamID] = {
			minimum = amount,
			owed = 0,
			paid = 0,
			paidLastInterval = 0,
		}
	end
	resourceIncome.active = true
end

GG.MissionAPIActionHelper.setMinimumMetalIncome = function(teamID, metal)
	setMinimumIncome(teamID, "metal", metal)
end

GG.MissionAPIActionHelper.setMinimumEnergyIncome = function(teamID, energy)
	setMinimumIncome(teamID, "energy", energy)
end

local function addIncomePerSecond(teamID, resource, amount)
	local rate = resourceIncome.rate
	rate[resource][teamID] = (rate[resource][teamID] or 0.0) + amount
	resourceIncome.active = true
end

GG.MissionAPIActionHelper.addMetalPerSecond = function(teamID, metal)
	addIncomePerSecond(teamID, "metal", metal)
end

GG.MissionAPIActionHelper.addEnergyPerSecond = function(teamID, energy)
	addIncomePerSecond(teamID, "energy", energy)
end

local function getMinimumIncome(resource, teamID, teamMinimum)
	local _, _, isDead, _, _, _, incomeMultiplier = spGetTeamInfo(teamID, false)
	---@cast isDead boolean -- FIXME
	if isDead or incomeMultiplier <= 0 then
		return 0.0
	end
	local reportedIncome = select(4, spGetTeamResources(teamID, resource)) ---@as number
	-- The reported income is the last window's total which includes any minimum amounts received:
	local incomeWithoutPayments = reportedIncome / incomeMultiplier - teamMinimum.paidLastInterval
	return math.max(0.0, teamMinimum.minimum - incomeWithoutPayments)
end

local function addMinimumIncome(resource, frame)
	local closedInterval = frame % incomeReportFrames == 0 and frame >= 2 * incomeReportFrames
	for teamID, teamMinimum in pairs(resourceIncome.minimum[resource]) do
		if closedInterval then
			teamMinimum.owed = getMinimumIncome(resource, teamID, teamMinimum)
		end
		if teamMinimum.owed > 0 then
			local payment = teamMinimum.owed * 0.5
			spAddTeamResource(teamID, resource, payment)
			teamMinimum.paid = teamMinimum.paid + payment
		end
		if closedInterval then
			teamMinimum.paidLastInterval = teamMinimum.paid
			teamMinimum.paid = 0
		end
	end
end

local function addIncomeRate(resource)
	for teamID, amount in pairs(resourceIncome.rate[resource]) do
		if amount > 0 then
			spAddTeamResource(teamID, resource, amount * 0.5)
		elseif amount < 0 then
			spUseTeamResource(teamID, resource, -amount * 0.5)
		end
	end
end

function gadget:GameFrame(frame)
	if resourceIncome.active and frame % incomeUpdateFrames == 0 then
		addIncomeRate("metal")
		addIncomeRate("energy")
		addMinimumIncome("metal", frame)
		addMinimumIncome("energy", frame)
	end
end

local function onSkipCutscene(_, playerID)
	local isSpectator = select(3, Spring.GetPlayerInfo(playerID, false))
	if not isSpectator and GG["MissionAPI"] then
		GG["MissionAPI"].Modules.Cutscenes.SkipCutscene()
	end
end

function gadget:Initialize()
	if not Spring.GetGameRulesParam("inMission") then
		gadgetHandler:RemoveGadget()
		return
	end
	gadgetHandler:RegisterLuaMsg(MESSAGE_SKIP_CUTSCENE, onSkipCutscene)
end

function gadget:Shutdown()
	GG.MissionAPIActionHelper = nil
end
