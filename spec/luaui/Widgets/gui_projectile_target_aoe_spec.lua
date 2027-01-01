local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local WIDGET_PATH = "luaui/Widgets/gui_projectile_target_aoe.lua"

local NUKE, ROCKET = 1, 2
local SILO, ROCKET_TRUCK, TANK = 1, 2, 3
local MY_TEAM, ALLY_TEAM, ENEMY_TEAM = 0, 1, 2

local function weaponDef(name, aoe, customParams)
	return {
		name = name,
		type = "StarburstLauncher",
		interceptor = 0,
		damageAreaOfEffect = aoe,
		customParams = customParams,
		range = 5000,
		projectilespeed = 10,
		uptime = 1,
		turnRate = 0.1,
		weaponAcceleration = 1,
		flightTime = 3000,
	}
end

describe("luaui.Widgets.gui_projectile_target_aoe", function()
	---@type any, any, any, any, any, any, any, any, any, any, any
	local env, widget, scans, projectiles, unitTeams, unitDefIDs, myTeam, isSpectator, rotations, vertices, listCalls

	local function allyTeamOf(teamID)
		return teamID == ENEMY_TEAM and 1 or 0
	end

	local function scan()
		scans = 0
		widget:Update(1)
		return scans
	end

	-- One rotation per nuke; returns how many were drawn.
	local function drawNukes()
		rotations, vertices, listCalls = {}, 0, 0
		widget:DrawWorld()
		return #rotations
	end

	before_each(function()
		scans, projectiles, unitTeams, unitDefIDs = 0, {}, {}, {}
		myTeam, isSpectator, rotations, vertices, listCalls = MY_TEAM, false, {}, 0, 0
		local noop = function() end
		local clock = 100
		env = SpecEnv.new({
			WG = {},
			math = { tau = 2 * math.pi },
			Game = { gameSpeed = 30, mapSizeX = 4096, mapSizeZ = 4096 },
			GL = { LINE_LOOP = 1, LINES = 2, TRIANGLES = 3 },
			includes = {
				["luaui/Include/minimap_utils.lua"] = { ROTATION = {}, getCurrentMiniMapRotationOption = noop },
			},
			UnitDefs = {
				[SILO] = { weapons = { { weaponDef = NUKE } } },
				[ROCKET_TRUCK] = { weapons = { { weaponDef = ROCKET } } },
				[TANK] = { weapons = {} },
			},
			WeaponDefs = {
				[NUKE] = weaponDef("nuke", 960, { nuclear = "1" }),
				[ROCKET] = weaponDef("rocket", 100, {}),
			},
			os = {
				clock = function()
					clock = clock + 0.1
					return clock
				end,
			},
			Spring = {
				GetAllProjectiles = function(excludeWeapons, excludePieces)
					assert.is_false(excludeWeapons)
					assert.is_true(excludePieces)
					scans = scans + 1
					local ids = {}
					for proID in pairs(projectiles) do
						ids[#ids + 1] = proID
					end
					return ids
				end,
				GetProjectileDefID = function(proID)
					return projectiles[proID].defID
				end,
				GetProjectileTeamID = function(proID)
					return projectiles[proID].teamID
				end,
				GetProjectileTarget = function()
					return 103, { 1000, 0, 1000 }
				end,
				GetProjectilePosition = function()
					return 100, 500, 100
				end,
				GetProjectileVelocity = function()
					return 0, 10, 0, 10
				end,
				GetProjectileTimeToLive = function()
					return 2990
				end,
				GetGroundHeight = function()
					return 0
				end,
				GetGroundExtremes = function()
					return 0, 0, 0, 0
				end,
				TraceRayGroundBetweenPositions = noop,
				GetLocalAllyTeamID = function()
					return allyTeamOf(myTeam)
				end,
				GetLocalTeamID = function()
					return myTeam
				end,
				GetTeamInfo = function(teamID)
					return teamID, 0, false, false, "", allyTeamOf(teamID)
				end,
				GetUnitAllyTeam = function(unitID)
					return allyTeamOf(unitTeams[unitID])
				end,
				GetAllUnits = function()
					local units = {}
					for unitID in pairs(unitTeams) do
						units[#units + 1] = unitID
					end
					return units
				end,
				GetUnitDefID = function(unitID)
					return unitDefIDs[unitID]
				end,
				GetUnitTeam = function(unitID)
					return unitTeams[unitID]
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				IsGUIHidden = function()
					return false
				end,
				GetSpectatingState = function()
					return isSpectator, isSpectator
				end,
				IsSphereInView = function()
					return true
				end,
				GetCameraPosition = function()
					return 0, 1000, 0
				end,
			},
			gl = {
				BeginEnd = function(_, func, ...)
					func(...)
				end,
				Vertex = function()
					vertices = vertices + 1
				end,
				CreateList = function(func, ...)
					func(...)
					return 1
				end,
				CallList = function()
					listCalls = listCalls + 1
				end,
				Rotate = function(degrees)
					rotations[#rotations + 1] = degrees
				end,
				Color = noop,
				DeleteList = noop,
				DepthTest = noop,
				LineWidth = noop,
				PopMatrix = noop,
				PushMatrix = noop,
				Scale = noop,
				Translate = noop,
			},
		})
		env.widget = {}
		SpecEnv.include(env, WIDGET_PATH)
		widget = env.widget
	end)

	local function addUnit(unitID, unitDefID, teamID)
		unitTeams[unitID], unitDefIDs[unitID] = teamID, unitDefID
		widget:UnitCreated(unitID, unitDefID, teamID)
	end

	it("scans only while a launcher exists or a missile is tracked", function()
		widget:Initialize()
		assert.are.equal(1, scan())
		assert.are.equal(0, scan())

		addUnit(10, TANK, MY_TEAM)
		addUnit(11, SILO, ENEMY_TEAM)
		addUnit(12, ROCKET_TRUCK, ALLY_TEAM)
		assert.are.equal(0, scan())

		addUnit(13, SILO, ALLY_TEAM)
		assert.are.equal(1, scan())

		projectiles[1] = { defID = NUKE, teamID = ALLY_TEAM }
		widget:UnitDestroyed(13)
		assert.are.equal(1, scan())
		assert.are.equal(1, scan()) -- the missile outlives its silo
		projectiles[1] = nil
		scan()
		assert.are.equal(0, scan())
	end)

	it("follows a launcher that changes team", function()
		widget:Initialize()
		scan()
		addUnit(10, ROCKET_TRUCK, MY_TEAM)
		assert.are.equal(1, scan())
		unitTeams[10] = ENEMY_TEAM
		widget:UnitTaken(10, ROCKET_TRUCK, MY_TEAM, ENEMY_TEAM)
		widget:UnitGiven(10, ROCKET_TRUCK, ENEMY_TEAM, MY_TEAM)
		scan()
		assert.are.equal(0, scan())
		unitTeams[10] = MY_TEAM
		widget:UnitGiven(10, ROCKET_TRUCK, MY_TEAM, ENEMY_TEAM)
		assert.are.equal(1, scan())
	end)

	it("shows an ally's nuke, but neither an ally's rocket nor an enemy nuke", function()
		unitTeams[1], unitDefIDs[1] = ALLY_TEAM, SILO
		widget:Initialize()
		projectiles[1] = { defID = NUKE, teamID = ALLY_TEAM }
		scan()
		assert.are.equal(1, drawNukes())
		scan()
		assert.are.equal(1, drawNukes()) -- not dropped as stale

		projectiles = { [2] = { defID = NUKE, teamID = ENEMY_TEAM }, [3] = { defID = ROCKET, teamID = ALLY_TEAM } }
		scan()
		assert.are.equal(0, drawNukes())
	end)

	it("draws a nuke from static lists", function()
		unitTeams[1], unitDefIDs[1] = MY_TEAM, SILO
		widget:Initialize()
		projectiles[1] = { defID = NUKE, teamID = MY_TEAM }
		scan()
		drawNukes()
		drawNukes()
		assert.are.equal(0, vertices)
		assert.are.equal(24, listCalls) -- 960 / 40 layers
	end)

	it("keeps the indicators when another player changes, and for a spectator who switches team", function()
		unitTeams[1], unitDefIDs[1] = MY_TEAM, SILO
		widget:Initialize()
		projectiles[1] = { defID = NUKE, teamID = MY_TEAM }
		scan()
		widget:PlayerChanged(5)
		assert.are.equal(1, drawNukes())

		isSpectator = true
		widget:PlayerChanged(0)
		assert.are.equal(0, drawNukes())
		scan()
		assert.are.equal(1, drawNukes())
		myTeam = ENEMY_TEAM
		widget:PlayerChanged(0)
		assert.are.equal(1, drawNukes())
	end)
end)
