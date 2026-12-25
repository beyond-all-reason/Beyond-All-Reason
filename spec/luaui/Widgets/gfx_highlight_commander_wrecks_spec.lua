local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local function loadHighlights()
	local state = {
		scans = 0,
		fullView = false,
		allyTeam = 0,
		colors = { [0] = { 1, 0, 0 }, [1] = { 0, 1, 0 } },
		features = {
			[11] = { team = 1, resurrect = "armcom" },
			[12] = { team = -1, resurrect = "armcom" },
			[13] = { team = 0 },
		},
		beams = {},
		positions = {},
	}
	local vao = {}
	local env = SpecEnv.new({
		widget = {},
		WG = {},
		GL = {},
		gl = {
			CreateShader = function() end,
			GetVBO = function()
				return { Define = function() end, Upload = function() end }
			end,
			LuaShader = setmetatable({
				GetEngineUniformBufferDefs = function()
					return ""
				end,
			}, {
				__call = function()
					return {
						Initialize = function()
							return true
						end,
						Finalize = function() end,
					}
				end,
			}),
			InstanceVBOTable = {
				makeInstanceVBOTable = function()
					return { usedElements = 0, instanceIDtoIndex = {}, instanceData = {}, instanceStep = 9 }
				end,
				makeVAOandAttach = function()
					return vao
				end,
				fillVAOSlots = function(value)
					return value
				end,
				clearInstanceTable = function(instances)
					instances.usedElements = 0
					instances.instanceIDtoIndex = {}
					state.beams = {}
				end,
				uploadAllElements = function() end,
				pushElementInstance = function(instances, data, id)
					local index = instances.instanceIDtoIndex[id]
					if not index then
						index = instances.usedElements + 1
						instances.usedElements = index
						instances.instanceIDtoIndex[id] = index
					end
					for i = 1, 9 do
						instances.instanceData[(index - 1) * 9 + i] = data[i]
					end
					state.positions[id] = { data[1], data[3] }
					state.beams[id] = { data[6], data[7], data[8], data[9] }
				end,
				popElementInstance = function(instances, id)
					instances.usedElements = instances.usedElements - 1
					instances.instanceIDtoIndex[id] = nil
					state.beams[id] = nil
				end,
			},
		},
		UnitDefs = { { name = "armcom", customParams = { iscommander = "1" } } },
		Spring = {
			GetAllFeatures = function()
				state.scans = state.scans + 1
				local ids = {}
				for id in pairs(state.features) do
					ids[#ids + 1] = id
				end
				return ids
			end,
			GetFeatureResurrect = function(id)
				return state.features[id].resurrect or ""
			end,
			GetFeatureTeam = function(id)
				return state.features[id].team
			end,
			GetFeatureResources = function()
				return 100
			end,
			GetFeaturePosition = function(id)
				return state.features[id].x or 1, 2, 3
			end,
			GetGroundHeight = function()
				return 0
			end,
			GetTeamColor = function(teamID)
				return unpack(state.colors[teamID] or {})
			end,
			GetSpectatingState = function()
				return true, state.fullView
			end,
			GetLocalAllyTeamID = function()
				return state.allyTeam
			end,
			GetLocalPlayerID = function()
				return 4
			end,
		},
		widgetHandler = {
			RemoveWidget = function() end,
		},
	})
	SpecEnv.include(env, "luaui/Widgets/gfx_highlight_commander_wrecks.lua")
	env.widget:Initialize()
	return env.widget, state
end

describe("Highlight Commander Wrecks", function()
	it("gives a wreck of no team the default color", function()
		local _, state = loadHighlights()
		assert.are.same({ 0, 1, 0, 0.5 }, state.beams[11])
		assert.are.same({ 0.9, 0.5, 1, 0.5 }, state.beams[12])
		assert.is_nil(state.beams[13])
	end)

	it("follows changed team colors", function()
		local widget, state = loadHighlights()
		state.colors[1] = { 0, 0, 1 }
		widget:TeamColorsChanged()
		assert.are.same({ 0, 0, 1, 0.5 }, state.beams[11])
	end)

	it("scans again only for a changed view of the local player", function()
		local widget, state = loadHighlights()
		widget:Update(0.03)
		widget:PlayerChanged(2)
		widget:PlayerChanged(4)
		assert.are.equal(1, state.scans)

		state.allyTeam = 1
		widget:PlayerChanged(4)
		assert.are.equal(2, state.scans)
		state.fullView = true
		widget:PlayerChanged(4)
		assert.are.equal(3, state.scans)
	end)

	it("adds a wreck that becomes resurrectable right after its creation", function()
		local widget, state = loadHighlights()
		state.features[14] = { team = 0 }
		state.features[15] = { team = 0 }
		state.features[16] = { team = 0, resurrect = "armcom" }
		widget:FeatureCreated(14)
		widget:FeatureCreated(15)
		widget:FeatureCreated(16)
		assert.is_nil(state.beams[14])
		assert.is_not_nil(state.beams[16])

		state.features[14].resurrect = "armcom"
		state.features[15].resurrect = "armcom"
		widget:FeatureDestroyed(15)
		widget:Update(0.03)
		assert.is_not_nil(state.beams[14])
		assert.is_nil(state.beams[15])
		assert.are.equal(1, state.scans)
	end)

	it("keeps the beam on a wreck that moved", function()
		local widget, state = loadHighlights()
		state.features[11].x = 50
		widget:Update(0.6)
		assert.are.same({ 50, 3 }, state.positions[11])
		assert.are.same({ 1, 3 }, state.positions[12])
		assert.are.equal(1, state.scans)
	end)

	it("checks a new feature only once", function()
		local widget, state = loadHighlights()
		state.features[14] = { team = 0 }
		widget:FeatureCreated(14)
		widget:Update(0.03)
		state.features[14].resurrect = "armcom"
		widget:Update(0.03)
		assert.is_nil(state.beams[14])
	end)
end)
