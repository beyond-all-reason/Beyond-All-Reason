local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local function loadGhostRadar(fullView)
	local state = {
		callins = {
			Update = true,
			UnitEnteredRadar = true,
			UnitLeftRadar = true,
			UnitEnteredLos = true,
			UnitLeftLos = true,
			UnitCreated = true,
			UnitDestroyed = true,
		},
		fullView = fullView or false,
		allyTeam = 0,
		frame = 1000,
		x = 500,
		z = 500,
		direction = { 1, 0, 0 },
		shapes = {},
		draws = 0,
		removed = false,
		iconDrawn = true,
	}
	local nextShape = 0
	local env = SpecEnv.new({
		widget = {},
		WG = {
			DrawUnitShapeGL4 = function(unitDefID, x, y, z, heading, _, teamID, _, _, shape)
				if not shape then
					nextShape = nextShape + 1
					shape = nextShape
				end
				state.draws = state.draws + 1
				state.shapes[shape] = { unitDefID = unitDefID, x = x, z = z, heading = heading, teamID = teamID }
				return shape
			end,
			StopDrawUnitShapeGL4 = function(shape)
				assert.is_not_nil(state.shapes[shape])
				state.shapes[shape] = nil
			end,
		},
		UnitDefs = {
			{ isBuilding = false, isFactory = false, model = { textures = { tex1 = "Arm_color.dds" } } },
		},
		Spring = {
			GetSpectatingState = function()
				return true, state.fullView
			end,
			GetMyAllyTeamID = function()
				return state.allyTeam
			end,
			GetGaiaTeamID = function()
				return 9
			end,
			GetGameFrame = function()
				return state.frame
			end,
			UnitIconGetDraw = function()
				return state.iconDrawn
			end,
			GetUnitDefID = function()
				return 1
			end,
			GetUnitDirection = function()
				return unpack(state.direction)
			end,
			GetUnitPosition = function()
				if state.x then
					return state.x, 0, state.z
				end
			end,
		},
		widgetHandler = {
			UpdateCallIn = function(_, name)
				state.callins[name] = true
			end,
			RemoveCallIn = function(_, name)
				state.callins[name] = nil
			end,
			RemoveWidget = function()
				state.removed = true
			end,
		},
	})
	SpecEnv.include(env, "luaui/Widgets/unit_ghostradar_gl4.lua")
	env.widget:Initialize()
	return env.widget, state, env
end

local function advance(widget, state, frames, dx, dz)
	for _ = 1, frames do
		state.frame = state.frame + 1
		state.x, state.z = state.x + dx, state.z + dz
		widget:Update(0.03)
	end
end

local function onlyShape(state)
	local _, shape = next(state.shapes)
	return shape
end

describe("Ghost Radar GL4", function()
	it("runs Update only while there are ghosts", function()
		local widget, state = loadGhostRadar()
		assert.is_nil(state.callins.Update)

		widget:UnitEnteredLos(5, 2)
		assert.is_nil(state.callins.Update)
		widget:UnitLeftLos(5, 2)
		assert.is_true(state.callins.Update)
		assert.are.equal(2, onlyShape(state).teamID)

		widget:UnitLeftRadar(5, 2)
		assert.is_nil(onlyShape(state))
		assert.is_nil(state.callins.Update)
	end)

	it("drops a ghost whose blip is gone", function()
		local widget, state = loadGhostRadar()
		widget:UnitEnteredLos(5, 2)
		widget:UnitLeftLos(5, 2)
		state.x = nil
		state.frame = state.frame + 1
		widget:Update(0.03)
		assert.is_nil(onlyShape(state))
		assert.is_nil(state.callins.Update)
	end)

	it("forgets everything when the spectated allyteam changes", function()
		local widget, state = loadGhostRadar()
		widget:UnitEnteredLos(5, 2)
		widget:UnitLeftLos(5, 2)

		widget:PlayerChanged(3) -- someone else, same view
		assert.is_not_nil(onlyShape(state))

		state.allyTeam = 1
		widget:PlayerChanged(0)
		assert.is_nil(onlyShape(state))
		assert.is_nil(state.callins.Update)
		assert.are.same({}, widget:GetConfigData().dots)
	end)

	it("listens to no unit events with full view", function()
		local widget, state = loadGhostRadar(true)
		assert.is_nil(next(state.callins))

		state.fullView = false
		widget:PlayerChanged(0)
		assert.is_true(state.callins.UnitEnteredLos)
		assert.is_true(state.callins.UnitLeftLos)
		assert.is_nil(state.callins.Update)
	end)

	it("faces the direction last seen, then the one the blip moves in", function()
		local widget, state = loadGhostRadar()
		widget:UnitEnteredLos(5, 2)
		state.direction = {} -- not readable out of LOS
		widget:UnitLeftLos(5, 2)
		assert.is_near(math.pi / 2, onlyShape(state).heading, 1e-6)

		advance(widget, state, 60, 0.3, -0.3) -- radar error only
		assert.is_near(math.pi / 2, onlyShape(state).heading, 1e-6)

		advance(widget, state, 60, 0, -2)
		assert.is_near(-1, math.cos(onlyShape(state).heading), 1e-3)
		advance(widget, state, 60, -2, 0)
		assert.is_near(-1, math.sin(onlyShape(state).heading), 1e-3)
	end)

	it("does not redraw a resting ghost", function()
		local widget, state = loadGhostRadar()
		widget:UnitEnteredLos(5, 2)
		widget:UnitLeftLos(5, 2)
		advance(widget, state, 60, 0, -2)
		advance(widget, state, 60, 0, 0)
		local draws = state.draws
		advance(widget, state, 60, 0, 0)
		assert.are.equal(draws, state.draws)
	end)

	it("hides a ghost while the unit's icon is hidden", function()
		local widget, state = loadGhostRadar()
		widget:UnitEnteredLos(5, 2)
		widget:UnitLeftLos(5, 2)

		state.iconDrawn = false
		advance(widget, state, 2, 0, 0)
		assert.is_nil(onlyShape(state))
		assert.is_true(state.callins.Update)

		state.iconDrawn = true
		advance(widget, state, 2, 0, 0)
		assert.are.equal(2, onlyShape(state).teamID)
	end)

	it("forgets a hidden ghost that leaves the radar", function()
		local widget, state = loadGhostRadar()
		widget:UnitEnteredLos(5, 2)
		widget:UnitLeftLos(5, 2)
		state.iconDrawn = false
		advance(widget, state, 1, 0, 0)

		widget:UnitLeftRadar(5, 2)
		assert.is_nil(state.callins.Update)
		widget:Shutdown()
	end)

	it("removes itself when the shape API was replaced", function()
		local widget, state, env = loadGhostRadar()
		widget:UnitEnteredLos(5, 2)
		env.WG.DrawUnitShapeGL4 = nil
		widget:UnitLeftLos(5, 2)
		assert.is_true(state.removed)
	end)
end)
