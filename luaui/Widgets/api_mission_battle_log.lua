local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Mission Battle Log API",
		desc = "Keeps the Mission API battle log translated, for the widgets that display it",
		date = "September 2026",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

local spGetGameRulesParam = Spring.GetGameRulesParam

-- Written by luarules/mission_api/battle_log.lua: one JSON entry per param, plus the count.
local COUNT_PARAM = "missionBattleLogCount"
local ENTRY_PARAM_PREFIX = "missionBattleLog_"

---@class MissionBattleLogMessage
---@field messageType integer
---@field message string as displayed to the player
---@field speakerKey string? the same for one speaker in every language
---@field speaker string? who says it, translated
---@field image string?

---@type MissionBattleLogEntry[]
local battleLogRaw = {}
---@type MissionBattleLogMessage[]
local battleLog = {}

local function translate(entry)
	return {
		messageType = entry.messageType,
		message = BAR.I18N(entry.messageKey, entry.messageData),
		speakerKey = entry.speakerKey,
		speaker = entry.speakerKey and BAR.I18N(entry.speakerKey),
		image = entry.image,
	}
end

local function readNewEntries()
	local count = spGetGameRulesParam(COUNT_PARAM) --[[@as integer?]]
	for i = #battleLogRaw + 1, count or 0 do
		local encoded = spGetGameRulesParam(ENTRY_PARAM_PREFIX .. i) --[[@as string]]
		local entry = Json.decode(encoded) --[[@as MissionBattleLogEntry]]
		battleLogRaw[i] = entry
		battleLog[i] = translate(entry)
	end
end

function widget:Initialize()
	if not spGetGameRulesParam("inMission") then
		widgetHandler:RemoveWidget()
		return
	end
	table.ensureTable(WG, "MissionAPI").BattleLog = battleLog
	widgetHandler:RegisterGlobal("MissionBattleLogChanged", readNewEntries)
	readNewEntries()
end

function widget:Shutdown()
	if WG.MissionAPI then
		WG.MissionAPI.BattleLog = nil
	end
	widgetHandler:DeregisterGlobal("MissionBattleLogChanged")
end

function widget:LanguageChanged()
	for i = 1, #battleLogRaw do
		battleLog[i] = translate(battleLogRaw[i])
	end
end
