-- The world of budget_spec.lua, places_spec.lua and spots_budget_spec.lua, which counts the queries of SimpleAI.
--
--   local world, game = BudgetWorld.newGame({ [0] = "SimpleAI" })
--   BudgetWorld.addUnits(world, 1, 20, BudgetWorld.CONSTRUCTOR, 0)
--   game.gadget:Initialize()
--   BudgetWorld.runFrames(world, game, 0, 14)

local SimpleAISupport = VFS.Include("spec/luarules/simpleai/support.lua")

local CONSTRUCTOR, SOLAR, TANK, MEX, ADVANCED_MEX = 1, 2, 3, 4, 5
local CMD_MOVE = 10

local BudgetWorld = { SLOT_FRAMES = 15, HUMAN_TEAM = 2, CONSTRUCTOR = CONSTRUCTOR, SOLAR = SOLAR, TANK = TANK }
BudgetWorld.MEX, BudgetWorld.ADVANCED_MEX = MEX, ADVANCED_MEX

-- The 50 buildings of a team stand in a row, 208 apart, and have 200 places beside them. With only the 15th tested one free
-- a search takes 97 queries: 2 for the list of buildings, 20 for that of the places, and 5 for each one tested. With the 10
-- of a project itself that uses up a frame.
local LONG_SEARCH = 15

---@class SimpleAIBudgetWorld
---@field units table<integer, { defID: integer, team: integer, x: number, z: number?, commands: integer, dead: boolean? }>
---@field freeAt number the first free one of the positions that a builder tests
---@field tests integer positions tested since the last build order
---@field tested { x: number, z: number }[] all that were ever tested
---@field blocked table<number, boolean> x of the positions that are never free
---@field queries integer those that the budget counts
---@field stands integer calls of TestMoveOrder
---@field radii number[] of the circles asked for
---@field builders integer[] those that got a build order in this frame
---@field orders { x: number, team: integer, slotTeam: integer }[] build orders
---@field projects integer
---@field sent integer[] army units that were sent to where they gather, and stand idle again at once

---@class SimpleAIBudgetGame : SimpleAISpecGame
---@field ai SimpleAIContext

---@param teams table<integer, string|false>
---@param freeAt number?
---@return SimpleAIBudgetWorld world
---@return SimpleAIBudgetGame game
function BudgetWorld.newGame(teams, freeAt)
	local world = { units = {}, freeAt = freeAt or LONG_SEARCH, tests = 0, blocked = {}, queries = 0, radii = {} }
	world.builders, world.orders, world.projects, world.sent, world.tested = {}, {}, 0, {}, {}
	world.stands = 0
	local game ---@type SimpleAIBudgetGame

	local function unitsWhere(test)
		local unitIDs = {}
		for unitID, unit in pairs(world.units) do
			if test(unit) then
				unitIDs[#unitIDs + 1] = unitID
			end
		end
		table.sort(unitIDs)
		return unitIDs
	end
	local function reader(read)
		return function(unitID)
			local unit = world.units[unitID] ---@type table?
			if unit then
				return read(unit)
			end
		end
	end

	local loaded = SimpleAISupport.load({
		teams = teams,
		afterFile = {
			-- GetTeamUnits leaves out the buildings.
			["levels.lua"] = function(ai)
				local CountUnits = ai.CountUnits
				function ai.CountUnits()
					CountUnits()
					for unitID, unit in pairs(world.units) do
						if unit.defID == SOLAR then
							ai.sites[unitID] = ai.NewSite(SOLAR, unit.x, unit.z, 0)
						end
					end
				end
			end,
			["economy.lua"] = function(ai)
				local StartProject = ai.SimpleConstructionProjectSelection
				function ai.SimpleConstructionProjectSelection(...)
					world.projects = world.projects + 1
					StartProject(...)
				end
			end,
		},
		spring = {
			-- Without the buildings, which get no orders.
			GetTeamUnits = function(teamID)
				return unitsWhere(function(unit)
					return unit.team == teamID and unit.defID ~= SOLAR
				end)
			end,
			GetUnitDefID = reader(function(unit)
				return unit.defID
			end),
			GetUnitTeam = reader(function(unit)
				return unit.team
			end),
			GetUnitIsDead = reader(function(unit)
				return unit.dead or false
			end),
			GetUnitIsBeingBuilt = function()
				return false
			end,
			GetUnitHealth = reader(function()
				return 100, 100
			end),
			GetUnitPosition = reader(function(unit)
				return unit.x, 50, unit.z or 1000
			end),
			GetUnitCommandCount = reader(function(unit)
				return unit.commands
			end),
			GetUnitCurrentCommand = function() end,
			GetUnitWorkerTask = function() end,
			GetUnitIsStunned = function()
				return false
			end,
			GetUnitNearestEnemy = function() end,
			GetTeamResources = function(_, resource)
				return resource == "energy" and 0 or 500, 1000, 0, 0
			end,
			GetTeamResourceStats = function()
				return 0, 0, 0, 0, 0
			end,
			SetTeamResource = function() end,
			GetGroundHeight = function()
				return 50
			end,
			GetGroundInfo = function()
				return 0, "metal", 1
			end,
			GetGameRulesParam = function() end,
			GetUnitsInCylinder = function(x, _, radius, teamID)
				world.queries = world.queries + 1
				world.radii[#world.radii + 1] = radius
				return unitsWhere(function(unit)
					local isWanted = not teamID or (unit.team == teamID and unit.defID == SOLAR)
					return isWanted and math.abs(unit.x - x) <= radius
				end)
			end,
			GetUnitsInRectangle = function()
				world.queries = world.queries + 1
				return {}
			end,
			-- Counted apart, as no search of today asks for it.
			TestMoveOrder = function()
				world.stands = world.stands + 1
				return true
			end,
			TestBuildOrder = function(_, x, _, z)
				world.queries, world.tests = world.queries + 1, world.tests + 1
				world.tested[#world.tested + 1] = { x = x, z = z }
				return not world.blocked[x] and world.tests >= world.freeAt and 2 or 0
			end,
			GiveOrderToUnit = function(unitID, cmdID, params)
				if cmdID == CMD_MOVE then
					world.sent[#world.sent + 1] = unitID
				elseif cmdID < 0 then
					local unit = world.units[unitID]
					unit.commands = 1
					world.tests = 0
					for _, site in pairs(game.ai.sites) do
						site.taken = nil -- the next search is as long
					end
					table.insert(world.builders, unitID)
					table.insert(world.orders, { x = params[1], team = unit.team, slotTeam = game.ai.slotTeamID })
				end
			end,
		},
	})

	---@cast loaded SimpleAIBudgetGame
	game = loaded

	-- The gadget finds no unit defs here, so the kinds are entered by hand.
	local ai = game.ai
	ai.actingDefs[CONSTRUCTOR], ai.actingDefs[TANK] = true, true
	ai.SimpleConstructorDefs[CONSTRUCTOR], ai.SimpleUndefinedUnitDefs[TANK] = true, true
	ai.fixedSize[SOLAR], ai.buildDistance[CONSTRUCTOR] = { x = 16, z = 16 }, 128
	ai.moveKindOf[CONSTRUCTOR], ai.moveKindOf[TANK] = "land", "land"
	ai.speedOf[CONSTRUCTOR], ai.speedOf[TANK] = 40, 60
	function ai.EnemySide()
		return 0, 0, 1
	end
	ai.SimpleExtractorDefs[MEX], ai.SimpleExtractorDefs[ADVANCED_MEX] = 0.001, 0.004
	for _, defID in ipairs({ CONSTRUCTOR, SOLAR, TANK, MEX, ADVANCED_MEX }) do
		ai.minGroundHeight[defID], ai.maxGroundHeight[defID] = -math.huge, math.huge
		ai.maxWeaponRange[defID], ai.groundRange[defID] = 0, 0
		ai.threat[defID], ai.standsOnLand[defID], ai.metalCost[defID] = 0, true, 100
	end
	local options = { generators = { SOLAR } }
	for _, kind in ipairs({
		"extractors",
		"converters",
		"turrets",
		"antiAirTurrets",
		"nanoTurrets",
		"radars",
		"factories",
		"energyStorages",
		"metalStorages",
	}) do
		options[kind] = {}
	end
	ai.BuildOptions[CONSTRUCTOR] = options
	-- So little energy that every project is a generator.
	ai.energyOutput[SOLAR], ai.energyCost[SOLAR], ai.buildValue[SOLAR] = 0.001, 0, 155
	return world, game
end

---@param world SimpleAIBudgetWorld
function BudgetWorld.addUnits(world, first, last, defID, team, x)
	for unitID = first, last do
		local z = defID == SOLAR and 1000 + unitID % 100 * 208 or nil -- on the build grid
		world.units[unitID] = { defID = defID, team = team, x = x or 1000, z = z, commands = 0 }
	end
end

---@return integer[][] byFrame the builders that got a build order in each frame
function BudgetWorld.runFrames(world, game, first, last)
	local byFrame = {}
	for frame = first, last do
		world.builders = {}
		game.gadget:GameFrame(frame)
		byFrame[#byFrame + 1] = world.builders
	end
	return byFrame
end

return BudgetWorld
