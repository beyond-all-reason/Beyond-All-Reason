local widget = widget ---@type Widget
-- referenced in Get/SetConfigData but never assigned anywhere (upstream bug);
-- declared so the config round-trip is explicit rather than a global read
local customNotifications = nil ---@type table?

local customNotificationTimers -- forward-decl: read in GetConfigData export

function widget:GetInfo()
	return {
		name = "Notifications",
		desc = "Does various voice/text notifications",
		author = "Doo, Floris",
		date = "2018",
		license = "GNU GPL, v2 or later",
		version = 1,
		layer = 5,
		enabled = true,
	}
end

-- Localized functions for performance
local mathRandom = math.random
local tableSort = table.sort

-- Localized Spring API for performance
local spGetUnitPosition = Spring.GetUnitPosition
local spGetMyTeamID = Spring.GetLocalTeamID
local spGetMouseState = Spring.GetMouseState
local spEcho = Spring.Echo
local spGetSpectatingState = Spring.GetSpectatingState

local defaultVoiceSet = "en/cephis"

local windFunctions = require("common/wind_functions")

local useDefaultVoiceFallback = Spring.GetConfigInt("NotificationsSubstitute", 0) == 1 --false    -- when a voiceset has missing file, try to load the default voiceset file instead
local playWelcome = Spring.GetConfigInt("WelcomeMessagePlayed", 0) == 0
local playedWelcome = false

local silentTime = 0.2 -- silent time between queued notifications
local globalVolume = 0.7
local muteWhenIdle = true
local idleTime = 10 -- after this much sec: mark user as idle
local displayMessages = true
local spoken = true
local idleBuilderNotificationDelay = 10 * 30 -- (in gameframes)
local updateCommandersFrames = Game.gameSpeed * 5

local victoryConditionAllyID = 999
if not (spGetSpectatingState() or Spring.IsReplay()) then
	victoryConditionAllyID = Spring.GetLocalAllyTeamID()
end

--------------------------------------------------------------------------------

-- lowercase keys: some files differ in case from their notification id
local wavFileLengths = {}
for path, length in pairs(require("sounds/sound_file_lengths")) do
	wavFileLengths[path:lower()] = length
end

local voiceSet = Spring.GetConfigString("voiceset", defaultVoiceSet)
if #VFS.DirList("sounds/voice/" .. voiceSet, "*.wav") == 0 then
	voiceSet = defaultVoiceSet
end

local LastPlay = {}
local notification = {}
local notificationList = {}
local notificationOrder = {}
local spGetGameFrame = Spring.GetGameFrame
local gameframe = spGetGameFrame()
local gameover = false

local lockPlayerID
local gaiaTeamID = Spring.GetGaiaTeamID()

local soundFolder = string.gsub("sounds/voice/" .. voiceSet .. "/", "\\", "/")
local soundEffectsFolder = string.gsub("sounds/voice-soundeffects/", "\\", "/")
local defaultSoundFolder = string.gsub("sounds/voice/" .. defaultVoiceSet .. "/", "\\", "/")

-- load and parse sound files/notifications
local notificationTable = require("sounds/voice/config")
if VFS.FileExists(soundFolder .. "config.lua") then
	local voicesetNotificationTable = VFS.Include(soundFolder .. "config.lua", {}, VFS.RAW_FIRST)
	notificationTable = table.merge(notificationTable, voicesetNotificationTable)
end

-- one recursive listing per voice folder instead of ~7,500 VFS.FileExists probes (a filesystem stat each on a miss);
-- lowercase like the VFS lookups, which ignore case (some files differ in case from their notification id)
local wavFilesByFolder = {}
local function wavFileExists(folder, path)
	local files = wavFilesByFolder[folder]
	if not files then
		files = {}
		for _, file in ipairs(VFS.DirList(folder, "*.wav", nil, true)) do
			files[file:gsub("\\", "/"):lower()] = true
		end
		wavFilesByFolder[folder] = files
	end
	return files[path:lower()] == true
end

local soundQueue = {}
local function getSoundQueueLength()
	local soundQueueLength = 0
	for priority, content in ipairs(soundQueue) do
		soundQueueLength = soundQueueLength + #content
	end
	return soundQueueLength
end

local nextSoundQueued = 0
local function processNotificationDefs()
	notification = {}
	notificationOrder = {}

	for notifID, notifDef in pairs(notificationTable) do
		local notifTexts = {}
		local notifSounds = {}
		local notifSoundsRare = {}
		local currentEntry = 1
		local currentEntryRare = 1
		if notifDef.notifText then
			notifTexts[currentEntry] = notifDef.notifText
		else
			notifTexts[currentEntry] = "tips.notifications."
				.. string.sub(notifID, 1, 1):lower()
				.. string.sub(notifID, 2)
		end
		if wavFileExists(soundFolder, soundFolder .. notifID .. ".wav") then
			notifSounds[currentEntry] = soundFolder .. notifID .. ".wav"
		end
		for i = 1, 20 do
			if wavFileExists(soundFolder, soundFolder .. notifID .. i .. ".wav") then
				currentEntry = currentEntry + 1
				notifSounds[currentEntry] = soundFolder .. notifID .. i .. ".wav"
			end
		end

		if useDefaultVoiceFallback and #notifSounds == 0 then
			if wavFileExists(defaultSoundFolder, defaultSoundFolder .. notifID .. ".wav") then
				notifSounds[currentEntry] = defaultSoundFolder .. notifID .. ".wav"
			end
			for i = 1, 20 do
				if wavFileExists(defaultSoundFolder, defaultSoundFolder .. notifID .. i .. ".wav") then
					currentEntry = currentEntry + 1
					notifSounds[currentEntry] = defaultSoundFolder .. notifID .. i .. ".wav"
				end
			end
		end

		if wavFileExists(soundFolder, soundFolder .. notifID .. "_rare" .. ".wav") then
			notifSoundsRare[currentEntryRare] = soundFolder .. notifID .. "_rare" .. ".wav"
		end
		for i = 1, 20 do
			if wavFileExists(soundFolder, soundFolder .. notifID .. "_rare" .. i .. ".wav") then
				currentEntryRare = currentEntryRare + 1
				notifSoundsRare[currentEntryRare] = soundFolder .. notifID .. "_rare" .. i .. ".wav"
			end
		end

		notification[notifID] = {
			delay = notifDef.delay or 2,
			priority = notifDef.priority or 3,
			stackedDelay = notifDef.stackedDelay, -- reset delay even with failed play
			textID = notifTexts[1],
			notext = notifDef.notext,
			customText = notifDef.notifText,
			voiceFiles = notifSounds,
			voiceFilesRare = notifSoundsRare,
			tutorial = notifDef.tutorial,
			soundEffect = notifDef.soundEffect,
			resetOtherEventDelay = notifDef.resetOtherEventDelay,
			rulesEnable = notifDef.rulesEnable,
			rulesDisable = notifDef.rulesDisable,
			rulesPlayOnlyIfEnabled = notifDef.rulesPlayOnlyIfEnabled,
			rulesPlayOnlyIfDisabled = notifDef.rulesPlayOnlyIfDisabled,
			playOnlyForAFK = notifDef.playOnlyForAFK,
			muteForAFK = notifDef.muteForAFK,
		}

		for i = 1, notification[notifID].priority do
			if not soundQueue[i] then
				soundQueue[i] = {}
			end
		end

		notificationList[notifID] = notificationList[notifID] ~= false -- (runs again when custom notifications are added)
		if not notifDef.tutorial then
			notificationOrder[#notificationOrder + 1] = notifID
		end
	end
end
processNotificationDefs()

local unitsOfInterestNames = {
	armemp = "UnitDetected/EmpSiloDetected",
	cortron = "UnitDetected/TacticalNukeSiloDetected",
	legperdition = "UnitDetected/LongRangeNapalmLauncherDetected",
	armsilo = "UnitDetected/NuclearSiloDetected",
	corsilo = "UnitDetected/NuclearSiloDetected",
	legsilo = "UnitDetected/NuclearSiloDetected",
	corint = "UnitDetected/LrpcDetected",
	armbrtha = "UnitDetected/LrpcDetected",
	leglrpc = "UnitDetected/LrpcDetected",
	corbuzz = "UnitDetected/CalamityDetected",
	armvulc = "UnitDetected/RagnarokDetected",
	legstarfall = "UnitDetected/StarfallDetected",
	armliche = "UnitDetected/LicheDetected",
	corjugg = "UnitDetected/BehemothDetected",
	corkorg = "UnitDetected/JuggernautDetected",
	armbanth = "UnitDetected/TitanDetected",
	armthor = "UnitDetected/ThorDetected",
	legeheatraymech = "UnitDetected/SolinvictusDetected",
	armatlas = "UnitDetected/AirTransportDetected",
	corvalk = "UnitDetected/AirTransportDetected",
	leglts = "UnitDetected/AirTransportDetected",
	armhvytrans = "UnitDetected/AirTransportDetected",
	corhvytrans = "UnitDetected/AirTransportDetected",
	legatrans = "UnitDetected/AirTransportDetected",
	armdfly = "UnitDetected/AirTransportDetected",
	corseah = "UnitDetected/AirTransportDetected",
	legstronghold = "UnitDetected/AirTransportDetected",
	legelrpcmech = "UnitDetected/AstraeusDetected",

	armraz = "UnitDetected/RazorbackDetected",
	armmar = "UnitDetected/MarauderDetected",
	armvang = "UnitDetected/VanguardDetected",
	armlun = "UnitDetected/LunkheadDetected",
	armepoch = "UnitDetected/EpochDetected",
	cordemon = "UnitDetected/DemonDetected",
	corshiva = "UnitDetected/ShivaDetected",
	corsok = "UnitDetected/CataphractDetected",
	corkarg = "UnitDetected/KarganethDetected",
	corcat = "UnitDetected/CatapultDetected",
	corblackhy = "UnitDetected/BlackHydraDetected",
	legeshotgunmech = "UnitDetected/PraetorianDetected",
	legjav = "UnitDetected/JavelinDetected",
	legeallterrainmech = "UnitDetected/MyrmidonDetected",
	legkeres = "UnitDetected/KeresDetected",
	legehovertank = "UnitDetected/CharybdisDetected",
	legerailtank = "UnitDetected/DaedalusDetected",
	leganavyflagship = "UnitDetected/NeptuneDetected",
	leganavyartyship = "UnitDetected/CorinthDetected",

	armmanni = "UnitDetected/StarlightDetected",
	armmerl = "UnitDetected/AmbassadorDetected",
	armfboy = "UnitDetected/FatboyDetected",
	corsumo = "UnitDetected/MammothDetected",
	corhrk = "UnitDetected/ArbiterDetected",
	corgol = "UnitDetected/TzarDetected",
	corvroc = "UnitDetected/NegotiatorDetected",
	cortrem = "UnitDetected/TremorDetected",
	corban = "UnitDetected/BanisherDetected",
	corcrwh = "UnitDetected/DragonDetected",
	leghrk = "UnitDetected/ThanatosDetected",
	legsrail = "UnitDetected/ArquebusDetected",
	leginc = "UnitDetected/IncineratorDetected",
	legaheattank = "UnitDetected/PrometheusDetected",
	legmed = "UnitDetected/MedusaDetected",
	leginf = "UnitDetected/InfernoDetected",
	legfort = "UnitDetected/TyrannusDetected",
}

for name, unitDef in pairs(UnitDefNames) do
	if unitDef.customParams.drone then
		unitsOfInterestNames[name] = "UnitDetected/DroneDetected"
	end
end

-- convert unitname -> unitDefID
local unitsOfInterest = {}
for unitName, sound in pairs(unitsOfInterestNames) do
	if UnitDefNames[unitName] then
		unitsOfInterest[UnitDefNames[unitName].id] = sound
	end
	if UnitDefNames[unitName .. "_scav"] then
		unitsOfInterest[UnitDefNames[unitName .. "_scav"].id] = sound
	end
end
unitsOfInterestNames = nil

-- added this so they won't get immediately triggered after gamestart
LastPlay.YouAreOverflowingMetal = spGetGameFrame() + 1200
--LastPlay['YouAreOverflowingEnergy'] = spGetGameFrame()+300
LastPlay.YouAreWastingMetal = spGetGameFrame()
LastPlay.YouAreWastingEnergy = spGetGameFrame()
LastPlay.WholeTeamWastingMetal = spGetGameFrame()
LastPlay.WholeTeamWastingEnergy = spGetGameFrame()

local hasBuildMex = false
local hasBuildEnergy = false
local taggedUnitsOfInterest = {}
local idleBuilder = {}
local commanders = {}
local commandersDamages = {}
local passedTime = 0
local sec = 0
local suspendUntilSec = 0
local clearUntilSec = 0

local windNotGood = windFunctions.isWindBad()

local spIsUnitAllied = Spring.IsUnitAllied
local spGetUnitDefID = Spring.GetUnitDefID
local spIsUnitInView = Spring.IsUnitInView
local spGetUnitHealth = Spring.GetUnitHealth

local isIdle = false
local isCatchingUp = false
local lastMouseX, lastMouseY = spGetMouseState()

local isSpec = spGetSpectatingState()
local isReplay = Spring.IsReplay()
local myTeamID = spGetMyTeamID()
local myPlayerID = Spring.GetLocalPlayerID()
local myAllyTeamID = Spring.GetLocalAllyTeamID()
local myRank = select(9, Spring.GetPlayerInfo(myPlayerID))

local spGetTeamResources = Spring.GetTeamResources
local e_currentLevel, e_storage, e_pull, e_income, e_expense, e_share, e_sent, e_received =
	spGetTeamResources(myTeamID, "energy")
local m_currentLevel, m_storage, m_pull, m_income, m_expense, m_share, m_sent, m_received =
	spGetTeamResources(myTeamID, "metal")

local tutorialMode = (myRank == 0)
local doTutorialMode = tutorialMode
local tutorialPlayed = {} -- store the number of times a tutorial event has played across games
local tutorialPlayedThisGame = {} -- log that a tutorial event has played this game

local unitIsReadyTab = {
	{ UnitDefNames.armvulc.id, "UnitReady/RagnarokIsReady" },
	{ UnitDefNames.armbanth.id, "UnitReady/TitanIsReady" },
	{ UnitDefNames.armepoch.id, "UnitReady/FlagshipIsReady" },
	{ UnitDefNames.armthor.id, "UnitReady/ThorIsReady" },
	{ UnitDefNames.armfus.id, "UnitReady/FusionIsReady" },
	{ UnitDefNames.armckfus.id, "UnitReady/FusionIsReady" },
	{ UnitDefNames.armuwfus.id, "UnitReady/FusionIsReady" },
	{ UnitDefNames.armafus.id, "UnitReady/AdvancedFusionIsReady" },
	{ UnitDefNames.armsilo.id, "UnitReady/NuclearSiloIsReady" },

	{ UnitDefNames.corbuzz.id, "UnitReady/CalamityIsReady" },
	{ UnitDefNames.corkorg.id, "UnitReady/JuggernautIsReady" },
	{ UnitDefNames.corjugg.id, "UnitReady/BehemothIsReady" },
	{ UnitDefNames.corblackhy.id, "UnitReady/FlagshipIsReady" },
	{ UnitDefNames.corfus.id, "UnitReady/FusionIsReady" },
	{ UnitDefNames.coruwfus.id, "UnitReady/FusionIsReady" },
	{ UnitDefNames.corafus.id, "UnitReady/AdvancedFusionIsReady" },
	{ UnitDefNames.corsilo.id, "UnitReady/NuclearSiloIsReady" },

	{ UnitDefNames.legstarfall and UnitDefNames.legstarfall.id, "UnitReady/StarfallIsReady" },
	{ UnitDefNames.legelrpcmech and UnitDefNames.legelrpcmech.id, "UnitReady/AstraeusIsReady" },
	{ UnitDefNames.legeheatraymech and UnitDefNames.legeheatraymech.id, "UnitReady/SolinvictusIsReady" },
	{ UnitDefNames.leganavyflagship and UnitDefNames.leganavyflagship.id, "UnitReady/FlagshipIsReady" },
	{ UnitDefNames.legfus and UnitDefNames.legfus.id, "UnitReady/FusionIsReady" },
	{ UnitDefNames.leganavalfusion and UnitDefNames.leganavalfusion.id, "UnitReady/FusionIsReady" },
	{ UnitDefNames.legafus and UnitDefNames.legafus.id, "UnitReady/AdvancedFusionIsReady" },
	{ UnitDefNames.legsilo and UnitDefNames.legsilo.id, "UnitReady/NuclearSiloIsReady" },
}

if UnitDefNames.armcom_scav then -- quick check if scav units exist
	local unitIsReadyScavAppend = {}
	for i = 1, #unitIsReadyTab do
		if UnitDefNames[UnitDefs[unitIsReadyTab[1][1]].name .. "_scav"].id then
			unitIsReadyScavAppend[#unitIsReadyScavAppend + 1] =
				{ UnitDefNames[UnitDefs[unitIsReadyTab[i][1]].name .. "_scav"].id, unitIsReadyTab[i][2] }
		end
	end
	table.append(unitIsReadyTab, unitIsReadyScavAppend)
end

local hasMadeT2 = false

local isCommander = {}
local isBuilder = {}
local isMex = {}
local isRadar = {}
local isEnergyProducer = {}
local isWind = {}
local isAircraft = {}
local isT2 = {}
local isT2mobile = {}
local isT3mobile = {}
local isT4mobile = {}
local isMine = {}
for udefID, def in ipairs(UnitDefs) do
	if
		not string.find(def.name, "critter")
		and not string.find(def.name, "raptor")
		and (not def.modCategories or not def.modCategories.object)
	then
		if def.canFly and not def.customParams.drone then
			isAircraft[udefID] = true
		end
		if def.customParams.techlevel then
			if
				def.customParams.techlevel == "2"
				and not (def.customParams.iscommander or def.customParams.isscavcommander)
			then
				isT2[udefID] = true
			end
			if
				def.customParams.techlevel == "2"
				and not (def.customParams.iscommander or def.customParams.isscavcommander or def.isBuilding)
			then
				isT2mobile[udefID] = true
			end
			if def.customParams.techlevel == "3" and not def.isBuilding then
				isT3mobile[udefID] = true
			end
			if def.customParams.techlevel == "4" and not def.isBuilding then
				isT4mobile[udefID] = true --there are no units with this techlevel assigned, need to see which ones
			end
		end
		if def.modCategories.mine then
			isMine[udefID] = true
		end
		if def.customParams.iscommander or def.customParams.isscavcommander then
			isCommander[udefID] = true
		end
		if def.isBuilder and def.canAssist then
			isBuilder[udefID] = true
		end
		if def.windGenerator and def.windGenerator > 0 then
			isWind[udefID] = true
		end
		if def.extractsMetal > 0 then
			isMex[udefID] = true
		end
		if def.isBuilding and def.radarDistance > 1900 then
			isRadar[udefID] = true
		end
		if def.energyMake > 10 then
			isEnergyProducer[udefID] = def.energyMake
		end
	end
end

local function updateCommanders()
	local units = Spring.GetTeamUnits(myTeamID)
	for i = 1, #units do
		local unitID = units[i]
		local unitDefID = spGetUnitDefID(unitID)
		if isCommander[unitDefID] then
			commanders[unitID] = select(2, spGetUnitHealth(unitID)) -- maxhealth
		end
	end
end

local function isInQueue(event)
	for i, v in pairs(soundQueue) do
		for i2, v2 in pairs(soundQueue[i]) do
			if v2 == event then
				return true
			end
		end
	end
	return false
end

local notifRulesMemory = {}
local function checkNotificationRules(notifDef)
	if notifDef.rulesPlayOnlyIfDisabled then
		for i = 1, #notifDef.rulesPlayOnlyIfDisabled do
			if notifRulesMemory[notifDef.rulesPlayOnlyIfDisabled[i]] then
				return false
			end
		end
	end

	if notifDef.rulesPlayOnlyIfEnabled then
		for i = 1, #notifDef.rulesPlayOnlyIfEnabled do
			if not notifRulesMemory[notifDef.rulesPlayOnlyIfEnabled[i]] then
				return false
			end
		end
	end

	if notifDef.playOnlyForAFK and not isIdle then
		return false
	end

	if notifDef.muteForAFK and isIdle then
		return false
	end

	return true
end

local function applyNotificationRules(notifDef)
	if notifDef.rulesEnable then
		for i = 1, #notifDef.rulesEnable do
			if not notifRulesMemory[notifDef.rulesEnable[i]] then
				notifRulesMemory[notifDef.rulesEnable[i]] = true
			end
		end
	end

	if notifDef.rulesDisable then
		for i = 1, #notifDef.rulesEnable do
			if notifRulesMemory[notifDef.rulesDisable[i]] then
				notifRulesMemory[notifDef.rulesDisable[i]] = false
			end
		end
	end
end

local function queueNotification(event, forceplay)
	if Spring.GetGameFrame() > 20 or forceplay then
		if not isSpec or (isSpec and lockPlayerID ~= nil) or forceplay then
			if notificationList[event] and notification[event] then
				if not LastPlay[event] or (spGetGameFrame() >= LastPlay[event] + (notification[event].delay * 30)) then
					if not isInQueue(event) then
						if checkNotificationRules(notification[event]) then
							soundQueue[notification[event].priority][#soundQueue[notification[event].priority] + 1] =
								event
							applyNotificationRules(notification[event])
						else
							LastPlay[event] = spGetGameFrame() - ((notification[event].delay - 2) * 30)
						end
					end
				end

				if notification[event].stackedDelay then
					LastPlay[event] = spGetGameFrame()
				end
			end
		end
	end
end

function widget:RecvLuaMsg(message)
	if message:find("suspendNotifications ") then
		local duration = tonumber(message:sub(22))
		if duration and duration > 0 then
			suspendUntilSec = sec + duration
		end
	end
end

function widget:PlayerChanged(playerID)
	if myPlayerID == playerID then
		clearUntilSec = sec + 1
	end

	isSpec = spGetSpectatingState()
	myTeamID = spGetMyTeamID()
	myPlayerID = Spring.GetLocalPlayerID()
	myAllyTeamID = Spring.GetLocalAllyTeamID()
	doTutorialMode = (not isReplay and not isSpec and tutorialMode)
	updateCommanders()
end

local function gadgetNotificationEvent(msg)
	-- dont alert stuff for first 2 secs so gadgets can still spawn stuff without it triggering notifications
	if gameframe < 60 then
		return
	end

	local forceplay = (string.sub(msg, string.len(msg) - 1) == " y")
	if not isSpec or (isSpec and lockPlayerID ~= nil) or forceplay then
		local event = string.sub(msg, 1, string.find(msg, " ", nil, true) - 1)
		local player = string.sub(msg, string.find(msg, " ", nil, true) + 1, string.len(msg))
		if
			forceplay
			or (tonumber(player) and (tonumber(player) == Spring.GetLocalPlayerID()))
			or (isSpec and tonumber(player) == lockPlayerID)
		then
			queueNotification(event, forceplay)
		end
	end
end

local function addNotificationAccessors()
	for sound, params in pairs(notification) do
		WG.notifications["getNotification" .. sound] = function()
			return notificationList[sound] or false
		end
		WG.notifications["setNotification" .. sound] = function(value)
			notificationList[sound] = value
		end
	end
end

function widget:Initialize()
	widget:PlayerChanged()

	WG.notifications = {}
	addNotificationAccessors()
	WG.notifications.getNotificationList = function()
		local soundInfo = {}

		for i, event in pairs(notificationOrder) do
			soundInfo[#soundInfo + 1] =
				{ event, notificationList[event], notification[event].textID, #notification[event].voiceFiles }
		end

		tableSort(soundInfo, function(a, b)
			local nameA = BAR.I18N(a[3]) or ""
			local nameB = BAR.I18N(b[3]) or ""
			return string.lower(nameA) < string.lower(nameB)
		end)

		return soundInfo
	end
	WG.notifications.getTutorial = function()
		return tutorialMode
	end
	WG.notifications.setTutorial = function(value)
		tutorialMode = value
		if tutorialMode then
			tutorialPlayed = {}
		end
		widget:PlayerChanged()
	end
	WG.notifications.getVolume = function()
		return globalVolume
	end
	WG.notifications.setVolume = function(value)
		globalVolume = value
	end
	WG.notifications.getSpoken = function()
		return spoken
	end
	WG.notifications.setSpoken = function(value)
		spoken = value
	end
	WG.notifications.getMessages = function()
		return displayMessages
	end
	WG.notifications.setMessages = function(value)
		displayMessages = value
	end
	WG.notifications.addEvent = function(value, force)
		if notification[value] then
			queueNotification(value, force)
		end
	end
	WG.notifications.queueNotification = function(event, forceplay)
		queueNotification(event, forceplay)
	end
	WG.notifications.playNotification = function(event)
		if notification[event] then
			if notification[event].voiceFiles and #notification[event].voiceFiles > 0 then
				local m = #notification[event].voiceFiles > 1 and mathRandom(1, #notification[event].voiceFiles) or 1
				local mRare = #notification[event].voiceFilesRare > 1
						and mathRandom(1, #notification[event].voiceFilesRare)
					or 1
				if math.random() < 0.05 and notification[event].voiceFilesRare[mRare] then
					Spring.PlaySoundFile(notification[event].voiceFilesRare[mRare], globalVolume, "ui")
				elseif notification[event].voiceFiles[m] then
					Spring.PlaySoundFile(notification[event].voiceFiles[m], globalVolume, "ui")
				else
					spEcho('notification "' .. event .. '" missing sound file: #' .. m)
				end
			end
			if notification[event].soundEffect then
				Spring.PlaySoundFile(
					soundEffectsFolder .. notification[event].soundEffect .. ".wav",
					globalVolume,
					"ui"
				)
			end
			if displayMessages and WG.messages and notification[event].textID and not notification[event].notext then
				if not notification[event].customText then
					WG.messages.addMessage(BAR.I18N(notification[event].textID))
				else
					WG.messages.addMessage(notification[event].textID)
				end
			end
		end
	end

	WG.notifications.resetEventDelay = function(event)
		LastPlay[event] = spGetGameFrame()
	end

	WG.notifications.addNotificationDefs = function(tableOfNotifs)
		notificationTable = table.merge(notificationTable, tableOfNotifs)
		processNotificationDefs()
		addNotificationAccessors()
	end

	WG.notifications.addUnitDetected = function(unitName, notifName)
		if UnitDefNames[unitName] then
			unitsOfInterest[UnitDefNames[unitName].id] = notifName
		end
		if UnitDefNames[unitName .. "_scav"] then
			unitsOfInterest[UnitDefNames[unitName .. "_scav"].id] = notifName
		end
	end

	RegisteredCustomNotifWidgets = {}
	WG.notifications.registerCustomNotifWidget = function(widgetName)
		if not RegisteredCustomNotifWidgets[widgetName] then
			RegisteredCustomNotifWidgets[widgetName] = true
		end
	end

	WG.notifications.registeredCustomNotifWidgets = function()
		return RegisteredCustomNotifWidgets
	end

	if not WG.NotificationSoundDefsLoaded then -- To prevent reloads and warning spam when changing/refreshing announcers
		Spring.LoadSoundDef("gamedata/soundsVoice.lua")
		WG.NotificationSoundDefsLoaded = true
		Spring.Echo("Notification Sound Items Loaded")
	end

	if BAR.Utilities.Gametype.IsRaptors() and BAR.Utilities.Gametype.IsScavengers() then
		queueNotification("RaptorsAndScavsMixed")
	end
end

function widget:NotificationEvent(msg)
	gadgetNotificationEvent(msg)
end

function widget:Shutdown()
	WG.notifications = nil
end

function widget:GameFrame(gf)
	gameframe = gf
	if isSpec or (not displayMessages and not spoken) or gameframe < 60 then -- dont alert stuff for first 2 secs so gadgets can still spawn stuff without it triggering notifications
		return
	end

	if gameframe % 30 == 15 then
		e_currentLevel, e_storage, e_pull, e_income, e_expense, e_share, e_sent, e_received =
			spGetTeamResources(myTeamID, "energy")
		m_currentLevel, m_storage, m_pull, m_income, m_expense, m_share, m_sent, m_received =
			spGetTeamResources(myTeamID, "metal")

		-- raptors and scavs mixed check
		if BAR.Utilities.Gametype.IsRaptors() and BAR.Utilities.Gametype.IsScavengers() then
			queueNotification("RaptorsAndScavsMixed")
		end

		-- low resources check
		if e_currentLevel and (e_currentLevel / e_storage) < 0.025 and e_currentLevel < 3000 then
			queueNotification("LowPower")
		end

		if
			m_currentLevel
			and (m_currentLevel / m_storage) < 0.025
			and (m_income * 2 < m_pull or m_income + 100 < m_pull)
			and m_currentLevel < 1000
		then
			queueNotification("LowMetal")
		end

		-- idle builder check
		for unitID, frame in pairs(idleBuilder) do
			if Spring.GetUnitTeam(unitID) == myTeamID then
				if frame < gf and m_currentLevel > m_storage * 0.5 and e_currentLevel > e_storage * 0.5 then
					queueNotification("IdleConstructors")
					idleBuilder[unitID] = nil -- do not repeat
				end
			else
				idleBuilder[unitID] = nil
			end
		end

		-- max units check
		local maxUnits, currentUnits = Spring.GetTeamMaxUnits(myTeamID)
		if currentUnits >= maxUnits then
			queueNotification("MaxUnitsReached")
		end
	end

	if gameframe % updateCommandersFrames == 0 then
		updateCommanders()
	end
end

function widget:UnitCommand(unitID, unitDefID, unitTeamID, cmdID, cmdParams, cmdOptions, cmdTag)
	idleBuilder[unitID] = nil
end

function widget:UnitIdle(unitID)
	if isBuilder[spGetUnitDefID(unitID)] and not idleBuilder[unitID] then
		idleBuilder[unitID] = spGetGameFrame() + idleBuilderNotificationDelay
	end
end

function widget:UnitFinished(unitID, unitDefID, unitTeam)
	if not displayMessages and not spoken then
		return
	end

	if (not spIsUnitAllied(unitID)) or unitTeam == gaiaTeamID then
		return
	end

	if unitTeam == myTeamID then
		if not isCommander[unitDefID] then
			if isMex[unitDefID] then
				hasBuildMex = true
			end
			if isEnergyProducer[unitDefID] then
				hasBuildEnergy = true
			end
		end

		if isT2mobile[unitDefID] then
			queueNotification("UnitReady/Tech2UnitReady")
		elseif isT3mobile[unitDefID] then
			queueNotification("UnitReady/Tech3UnitReady")
		elseif isT4mobile[unitDefID] then
			queueNotification("UnitReady/Tech4UnitReady")
		end

		for index, tab in pairs(unitIsReadyTab) do -- Play Unit Is Ready notifs based on the table's content
			if unitDefID == tab[1] then
				queueNotification(tab[2])
				break
			end
		end
	end

	if #Spring.GetTeamList(myAllyTeamID) > 1 then
		if isT2mobile[unitDefID] then
			queueNotification("Tech2TeamReached")
		elseif isT3mobile[unitDefID] then
			queueNotification("Tech3TeamReached")
		elseif isT4mobile[unitDefID] then
			queueNotification("Tech4TeamReached")
		end
	end
end

function widget:UnitEnteredLos(unitID, unitTeam)
	if not displayMessages and not spoken then
		return
	end
	if gameover then
		return
	end
	if spIsUnitAllied(unitID) or unitTeam == gaiaTeamID then
		return
	end

	local udefID = spGetUnitDefID(unitID)

	-- single detection events below
	queueNotification("UnitDetected/EnemyDetected")
	if isAircraft[udefID] then
		queueNotification("UnitDetected/AircraftDetected")
	end
	if isT2mobile[udefID] then
		queueNotification("UnitDetected/Tech2UnitDetected")
	end
	if isT3mobile[udefID] then
		queueNotification("UnitDetected/Tech3UnitDetected")
	end
	if isT4mobile[udefID] then
		queueNotification("UnitDetected/Tech4UnitDetected")
	end
	if isMine[udefID] then
		-- ignore when far away
		local x, _, z = spGetUnitPosition(unitID)
		if #Spring.GetUnitsInCylinder(x, z, 1700, myTeamID) > 0 then
			queueNotification("UnitDetected/MinesDetected")
		end
	end

	-- notify about units of interest
	if udefID and unitsOfInterest[udefID] and not taggedUnitsOfInterest[unitID] then
		taggedUnitsOfInterest[unitID] = true
		queueNotification(unitsOfInterest[udefID])
	end
end

function widget:UnitTaken(unitID, unitDefID, unitTeam, newTeam)
	if unitTeam == myTeamID then -- unitTeam is the team that loses the unit
		commanders[unitID] = nil
		commandersDamages[unitID] = nil
		local maxUnits, currentUnits = Spring.GetTeamMaxUnits(myTeamID)
		if currentUnits >= maxUnits then
			queueNotification("MaxUnitsReached")
		end
	end
end

function widget:UnitGiven(unitID, unitDefID, unitTeam, oldTeam)
	if unitTeam == myTeamID then
		if isCommander[unitDefID] then
			commanders[unitID] = select(2, spGetUnitHealth(unitID))
		end
		local maxUnits, currentUnits = Spring.GetTeamMaxUnits(myTeamID)
		if currentUnits >= maxUnits then
			queueNotification("MaxUnitsReached")
		end
	end
end

function widget:UnitCreated(unitID, unitDefID, unitTeam)
	if not displayMessages and not spoken then
		return
	end
	if unitTeam == myTeamID then
		local maxUnits, currentUnits = Spring.GetTeamMaxUnits(myTeamID)
		if currentUnits >= maxUnits then
			queueNotification("MaxUnitsReached")
		end

		if not hasMadeT2 and isT2[unitDefID] then
			hasMadeT2 = true
		end

		if isCommander[unitDefID] then
			commanders[unitID] = select(2, spGetUnitHealth(unitID))
		end
		if windNotGood and isWind[unitDefID] then
			queueNotification("WindNotGood")
		end
	end
end

function widget:UnitDamaged(unitID, unitDefID, unitTeam, damage, paralyzer)
	if not displayMessages and not spoken then
		return
	end
	if unitTeam == myTeamID then
		-- notify when commander gets damaged
		if commanders[unitID] and not paralyzer then
			local x, y, z = spGetUnitPosition(unitID)
			local camX, camY, camZ = Spring.GetCameraPosition()
			if not spIsUnitInView(unitID) or math.diag(camX - x, camY - y, camZ - z) > 3000 then
				if not commandersDamages[unitID] then
					commandersDamages[unitID] = {}
				end
				local gameframe = spGetGameFrame()
				commandersDamages[unitID][gameframe] = (commandersDamages[unitID][gameframe] or 0) + damage -- called once per hit

				-- count total damage of last few secs
				local totalDamage = 0
				local startGameframe = gameframe - (5.5 * 30)
				for gf, damage in pairs(commandersDamages[unitID]) do
					if gf > startGameframe then
						totalDamage = totalDamage + damage
					else
						commandersDamages[unitID][gf] = nil
					end
				end
				if totalDamage >= commanders[unitID] * 0.2 and spGetUnitHealth(unitID) / commanders[unitID] <= 0.85 then
					queueNotification("ComHeavyDamage")
				end
			end
		end
	end
end

function widget:UnitDestroyed(unitID, unitDefID, teamID)
	taggedUnitsOfInterest[unitID] = nil
	commanders[unitID] = nil
	commandersDamages[unitID] = nil
end

local function getSoundDuration(soundFile)
	return wavFileLengths[string.sub(soundFile, 8):lower()] or 3
end

local function playNextSound()
	if getSoundQueueLength() > 0 then
		local event
		--Spring.Echo("soundQueue", soundQueue)
		for i = 1, #soundQueue do
			if #soundQueue[i] > 0 then
				event = soundQueue[i][1] .. ""
				table.remove(soundQueue[i], 1)
				break
			end
		end
		if not event then
			Spring.Echo(
				"Error: [NOTIFICATIONS] All queues are empty but it's still attempting to play a notification. FIX ME!"
			)
			return
		end

		if not muteWhenIdle or not isCatchingUp or notification[event].tutorial then
			if spoken and #notification[event].voiceFiles > 0 then
				if Spring.GetGameFrame() < 30 then
					math.randomseed(tonumber(math.ceil(os.clock() * 10))) -- brute force this because early game random seems not very random.
				end
				local m = #notification[event].voiceFiles > 1 and mathRandom(1, #notification[event].voiceFiles) or 1
				local mRare = #notification[event].voiceFilesRare > 1
						and mathRandom(1, #notification[event].voiceFilesRare)
					or 1
				if math.random() < 0.05 and notification[event].voiceFilesRare[mRare] then
					Spring.PlaySoundFile(notification[event].voiceFilesRare[mRare], globalVolume, "ui")
					nextSoundQueued = sec + getSoundDuration(notification[event].voiceFilesRare[mRare]) + silentTime

				elseif notification[event].voiceFiles[m] then
					Spring.PlaySoundFile(notification[event].voiceFiles[m], globalVolume, "ui")
					nextSoundQueued = sec + getSoundDuration(notification[event].voiceFiles[m]) + silentTime
				else
					spEcho('notification "' .. event .. '" missing sound file: #' .. m)
				end
			end
			if notification[event].soundEffect then
				Spring.PlaySoundFile(
					soundEffectsFolder .. notification[event].soundEffect .. ".wav",
					globalVolume,
					"ui"
				)
			end
			if displayMessages and WG.messages and notification[event].textID and not notification[event].notext then
				WG.messages.addMessage(BAR.I18N(notification[event].textID))
			end
		end

		LastPlay[event] = spGetGameFrame()
		if notification[event].resetOtherEventDelay and #notification[event].resetOtherEventDelay > 0 then
			for i = 1, #notification[event].resetOtherEventDelay do
				LastPlay[notification[event].resetOtherEventDelay[i]] = spGetGameFrame()
			end
		end

		-- for tutorial event: log number of plays
		if notification[event].tutorial then
			tutorialPlayed[event] = tutorialPlayed[event] and tutorialPlayed[event] + 1 or 1
			tutorialPlayedThisGame[event] = true
		end
	end
end

function widget:Update(dt)
	if not displayMessages and not spoken then
		return
	end

	sec = sec + dt
	passedTime = passedTime + dt
	if passedTime > 0.2 then
		passedTime = passedTime - 0.2
		if WG.lockcamera and WG.lockcamera.GetPlayerID ~= nil then
			lockPlayerID = WG.lockcamera.GetPlayerID()
		end

		if sec <= clearUntilSec then
			for i = 1, #soundQueue do
				soundQueue[i] = {}
			end
		end

		-- greet ahead of anything queued during loading (draft mode queues ChooseStartLoc right away)
		if not playedWelcome then
			local event = playWelcome and "Welcome" or "WelcomeShort"
			if playWelcome then
				Spring.SetConfigInt("WelcomeMessagePlayed", 1)
			end
			queueNotification(event, true)
			if #soundQueue > 1 and soundQueue[#soundQueue] == event then
				table.insert(soundQueue, 1, table.remove(soundQueue))
			end
			playWelcome = false
			playedWelcome = true
		end

		-- process sound queue
		if sec >= nextSoundQueued and sec >= suspendUntilSec then
			playNextSound()
		end

		-- check idle status
		local mouseX, mouseY = spGetMouseState()
		if mouseX ~= lastMouseX or mouseY ~= lastMouseY then
			lastUserInputTime = os.clock()
		end
		lastMouseX, lastMouseY = mouseX, mouseY
		isIdle = false
		isCatchingUp = false
		-- set user idle when no mouse movement or no commands have been given
		if lastUserInputTime and lastUserInputTime < os.clock() - idleTime then
			isIdle = true
		end
		if WG.rejoin and WG.rejoin.showingRejoining() then
			isIdle = true
			isCatchingUp = true
		end
	end
end

function widget:MousePress()
	lastUserInputTime = os.clock()
end

function widget:MouseWheel()
	lastUserInputTime = os.clock()
end

function widget:KeyPress()
	lastUserInputTime = os.clock()
end

function widget:GameStart()
	queueNotification("GameStarted", true)
end

function widget:GameOver(winningAllyTeams)
	gameover = true
	if victoryConditionAllyID ~= 999 then
		gameOverState = "defeat"
		for i = 1, #winningAllyTeams do
			if winningAllyTeams[i] == victoryConditionAllyID then
				gameOverState = "victory"
			end
		end
	else
		gameOverState = "neutral"
	end

	if (not winningAllyTeams) or (winningAllyTeams and #winningAllyTeams == 0) then
		gameOverState = "neutral"
	end

	for i = 1, #soundQueue do
		soundQueue[i] = {}
	end
	if gameOverState == "victory" then
		queueNotification("BattleVictory", true)
	elseif gameOverState == "defeat" then
		queueNotification("BattleDefeat", true)
	else
		queueNotification("BattleEnded", true)
	end
	--widgetHandler:RemoveWidget()
end

local gadgetPaused = false -- non-player pauses, usually do not announce this
function widget:GamePaused(playerID, isGamePaused)
	if gameover then
		return
	end
	if isGamePaused then
		gadgetPaused = Spring.GetGameRulesParam("gamePaused") == 1
		if not gadgetPaused then
			queueNotification("GamePaused", true)
		end
	elseif gadgetPaused then
		gadgetPaused = false
	else
		queueNotification("GameUnpaused", true)
	end
end

function widget:GetConfigData(data)
	return {
		customNotifications = customNotifications,
		notificationList = notificationList,
		globalVolume = globalVolume,
		spoken = spoken,
		displayMessages = displayMessages,
		LastPlay = LastPlay,
		tutorialMode = tutorialMode,
		tutorialPlayed = tutorialPlayed,
		tutorialPlayedThisGame = tutorialPlayedThisGame,
	}
end

function widget:SetConfigData(data)
	if data.notificationList ~= nil and type(data.notificationList) == "table" then
		for sound, enabled in pairs(data.notificationList) do
			-- keep the mutes of undefined ones too: custom notifications are added later by other widgets
			if notification[sound] or enabled == false then
				notificationList[sound] = enabled
			end
		end
	end
	if data.globalVolume ~= nil then
		globalVolume = data.globalVolume
	end
	if data.spoken ~= nil then
		spoken = data.spoken
	end
	if data.displayMessages ~= nil then
		displayMessages = data.displayMessages
	end
	if data.tutorialPlayed ~= nil then
		tutorialPlayed = data.tutorialPlayed
	end
	if data.tutorialMode ~= nil then
		tutorialMode = data.tutorialMode
		doTutorialMode = tutorialMode
	end
	if spGetGameFrame() > 0 then
		if data.LastPlay then
			LastPlay = data.LastPlay
		end
		if data.tutorialPlayedThisGame ~= nil then
			tutorialPlayedThisGame = data.tutorialPlayedThisGame
		end
	end
end

function widget:UnitCommandBatch(unitID, unitDefID, teamID)
	self:UnitCommand(unitID, unitDefID, teamID, CMD.ATTACK)
end
