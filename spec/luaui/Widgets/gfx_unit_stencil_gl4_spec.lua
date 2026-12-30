local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local TRACKING_CALLINS = {
	"VisibleUnitAdded",
	"VisibleUnitRemoved",
	"VisibleUnitsChanged",
	"FeatureCreated",
	"FeatureDestroyed",
	"DrawGenesis",
}

local function loadStencil()
	local state = {
		callins = {},
		singles = 0,
		full = {},
		renders = 0,
		clock = 100,
		features = { 11, 12, 13 },
		dead = {},
	}
	for _, name in ipairs(TRACKING_CALLINS) do
		state.callins[name] = true
	end
	local noop = function() end
	local anyMethod = {
		__index = function()
			return noop
		end,
	}
	-- one ID for a single change, a table of them for the whole buffer
	local function uploadIDs(_, ids)
		if type(ids) ~= "table" then
			state.singles = state.singles + 1
			ids = { ids }
		else
			state.full[#state.full + 1] = ids
		end
		for _, id in ipairs(ids) do
			assert.is_nil(state.dead[id], "a dead ID errors in the engine")
		end
	end
	local shader = setmetatable({
		Initialize = function()
			return true
		end,
	}, anyMethod)
	local gl = setmetatable({
		LuaShader = setmetatable({
			isGeometryShaderSupported = true,
			GetEngineUniformBufferDefs = function()
				return ""
			end,
		}, {
			__call = function()
				return shader
			end,
		}),
		GetVAO = function()
			return setmetatable({}, anyMethod)
		end,
		GetVBO = function()
			return setmetatable(
				{ InstanceDataFromUnitIDs = uploadIDs, InstanceDataFromFeatureIDs = uploadIDs },
				anyMethod
			)
		end,
		CreateTexture = function()
			return "stencil"
		end,
		RenderToTexture = function(_, draw)
			state.renders = state.renders + 1
			draw()
		end,
	}, anyMethod)
	local model = { minx = -5, miny = 0, minz = -5, maxx = 5, maxy = 10, maxz = 5 }
	local env = SpecEnv.new({
		widget = {},
		WG = { unittrackerapi = { visibleUnits = { [1] = 1, [2] = 1 } } },
		GL = {},
		gl = gl,
		UnitDefs = { { model = model } },
		FeatureDefs = { { model = model } },
		os = {
			clock = function()
				return state.clock
			end,
		},
		Spring = {
			GetConfigInt = noop,
			GetViewGeometry = function()
				return 1920, 1080
			end,
			GetFeatureDefID = function()
				return 1
			end,
			GetAllFeatures = function()
				return state.features
			end,
			ValidFeatureID = function(id)
				return not state.dead[id]
			end,
			ValidUnitID = function()
				return true
			end,
		},
		widgetHandler = {
			UpdateCallIn = function(_, name)
				state.callins[name] = true
			end,
			RemoveCallIn = function(_, name)
				state.callins[name] = nil
			end,
			RegisterGlobal = noop,
		},
	})
	SpecEnv.include(env, "modules/graphics/instancevbotable.lua")
	SpecEnv.include(env, "luaui/Widgets/gfx_unit_stencil_gl4.lua")
	env.widget:Initialize()
	state.unitTable = env.WG.VBOTableRegistry["unitStencilsVBO"]
	state.featureTable = env.WG.VBOTableRegistry["featurestencil VBO"]
	local request = env.WG.unitstencilapi.GetUnitStencilTexture
	return env.widget, state, request
end

describe("Unit Stencil GL4", function()
	it("tracks nothing until the stencil is asked for", function()
		local widget, state, request = loadStencil()
		assert.is_nil(next(state.callins))
		assert.are.equal(0, state.unitTable.usedElements)

		assert.are.equal("stencil", request())
		for _, name in ipairs(TRACKING_CALLINS) do
			assert.is_true(state.callins[name], name)
		end
		widget:DrawGenesis()
		assert.are.equal(2, state.unitTable.usedElements)
		assert.are.equal(3, state.featureTable.usedElements)
		assert.are.equal(2, #state.full)
		assert.are.equal(1, state.renders)
	end)

	it("uploads a few changes one by one and many at once", function()
		local widget, state, request = loadStencil()
		request()
		widget:DrawGenesis()
		state.full = {}

		request()
		widget:VisibleUnitAdded(3, 1)
		widget:VisibleUnitRemoved(1)
		assert.are.equal(2, state.singles)
		widget:DrawGenesis()
		assert.are.equal(0, #state.full)

		request()
		for unitID = 10, 60 do
			widget:VisibleUnitAdded(unitID, 1)
		end
		assert.is_true(state.singles < 25)
		widget:DrawGenesis()
		assert.are.equal(1, #state.full)
		assert.are.equal(53, state.unitTable.usedElements)
	end)

	it("uploads nothing while no one asks, and drops dead features before the full upload", function()
		local widget, state, request = loadStencil()
		request()
		widget:DrawGenesis()
		state.full = {}

		widget:VisibleUnitAdded(3, 1)
		widget:FeatureDestroyed(11)
		state.dead[13] = true -- an enemy wreck: no FeatureDestroyed
		widget:DrawGenesis()
		assert.are.equal(0, state.singles + #state.full)

		request()
		widget:DrawGenesis()
		assert.are.equal(2, #state.full)
		assert.are.equal(1, state.featureTable.usedElements)
		assert.are.equal(1, state.featureTable.instanceIDtoIndex[12])
	end)

	it("never moves a dead feature with a single upload", function()
		local widget, state, request = loadStencil()
		request()
		widget:DrawGenesis()
		state.full = {}

		request()
		state.dead[13] = true -- the last one, it would move into the free slot
		widget:FeatureDestroyed(11)
		assert.are.equal(0, state.singles)
		widget:DrawGenesis()
		assert.are.equal(1, #state.full)
		assert.are.equal(1, state.featureTable.usedElements)
		assert.are.equal(1, state.featureTable.instanceIDtoIndex[12])

		request()
		widget:FeatureCreated(14)
		widget:FeatureDestroyed(12)
		assert.are.equal(2, state.singles)
	end)

	it("stops after a long time without requests and refills on the next one", function()
		local widget, state, request = loadStencil()
		request()
		widget:DrawGenesis()
		state.clock = state.clock + 60
		widget:DrawGenesis()
		assert.is_true(state.callins.DrawGenesis)
		state.clock = state.clock + 61
		widget:DrawGenesis()
		assert.is_nil(next(state.callins))

		state.features = { 12, 14 }
		request()
		assert.is_true(state.callins.FeatureDestroyed)
		widget:DrawGenesis()
		assert.are.equal(2, state.featureTable.usedElements)
		assert.is_nil(state.featureTable.instanceIDtoIndex[11])
	end)
end)
