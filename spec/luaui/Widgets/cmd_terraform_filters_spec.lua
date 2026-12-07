-- Erosion settings survive a restart per map, and values outside a slider's range come back clamped.

local function stubs()
	return setmetatable({}, {
		__index = function()
			return function() end
		end,
	})
end

local function loadFilters(mapName, configData)
	local env = setmetatable({
		widget = {},
		WG = {},
		Spring = stubs(),
		gl = stubs(),
		VFS = stubs(),
		GL = {},
		Game = { squareSize = 8, mapSizeX = 1024, mapSizeZ = 1024, mapName = mapName },
	}, { __index = _G })
	require("luaui/Widgets/cmd_terraform_filters", env)
	if configData then
		env.widget:SetConfigData(configData)
	end
	env.widget:Initialize()
	return env.WG.TerraformFilters, env.widget
end

describe("luaui.Widgets.cmd_terraform_filters settings", function()
	it("restores the erosion settings saved on the same map", function()
		local filters, widget = loadFilters("Canyon")
		filters.setParam("rain", 0.12)
		filters.setParam("maskBlur", 6)
		filters.setPreviewMode("shape")
		local saved = widget:GetConfigData()

		local restored = loadFilters("Canyon", saved)
		assert.are.equal(0.12, restored.getParams().rain)
		assert.are.equal(6, restored.getParams().maskBlur)
		assert.are.equal("shape", restored.getPreviewMode())
	end)

	it("keeps each map's own settings", function()
		local canyon, canyonWidget = loadFilters("Canyon")
		canyon.setParam("iterations", 600)
		local saved = canyonWidget:GetConfigData()
		local dunes, dunesWidget = loadFilters("Dunes", saved)
		dunes.setParam("iterations", 90)
		saved = dunesWidget:GetConfigData()

		assert.are.equal(600, loadFilters("Canyon", saved).getParams().iterations)
		assert.are.equal(90, loadFilters("Dunes", saved).getParams().iterations)
	end)

	it("starts a map it has not seen from the last used settings", function()
		local filters, widget = loadFilters("Canyon")
		filters.setParam("capacity", 3.5)

		assert.are.equal(3.5, loadFilters("Mesa", widget:GetConfigData()).getParams().capacity)
	end)

	it("clamps saved values to the slider range and ignores unknown keys", function()
		local filters = loadFilters("Canyon", {
			version = 1,
			params = { iterations = 99999, rain = -1, bogus = 5 },
			maps = {},
		})
		assert.are.equal(2000, filters.getParams().iterations)
		assert.are.equal(0.005, filters.getParams().rain)
		assert.is_nil(filters.getParams().bogus)
	end)

	it("hands a map project its settings and takes them back clamped", function()
		local filters = loadFilters("Canyon")
		filters.setParam("rain", 0.12)
		local state = filters.getState()
		assert.are.equal("erosion", state.filter)
		assert.are.equal(0.12, state.params.rain)

		local other = loadFilters("Mesa")
		other.setState({ filter = "terraces", params = { rain = 99, iterations = 400, bogus = 1 } })
		assert.are.equal("terraces", other.getFilter())
		assert.are.equal(0.5, other.getParams().rain)
		assert.are.equal(400, other.getParams().iterations)
		assert.is_nil(other.getParams().bogus)
	end)
end)
