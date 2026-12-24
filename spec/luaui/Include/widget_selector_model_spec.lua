local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local function known(name, basename, active, fields)
	local info = {
		basename = basename,
		filename = "LuaUI/Widgets/" .. basename,
		desc = name .. " desc",
		fromZip = true,
		active = active,
	}
	for k, v in pairs(fields or {}) do
		info[k] = v
	end
	return info
end

-- A fresh model over a handler that knows a few widgets, as a window would set it up.
local function newModel()
	local handler = {
		knownWidgets = {
			["Widget Selector"] = known("Widget Selector", "widget_selector.lua", true),
			["Stand In"] = known("Stand In", "widget_selector_other.lua", false),
			["Top Thing"] = known("Top Thing", "gui_top.lua", true, { enabled = true }),
			["Off Thing"] = known("Off Thing", "gui_off.lua", false),
			["Cam Thing"] = known("Cam Thing", "camera_cam.lua", true),
			["Mine"] = known("Mine", "my_own.lua", true, { fromZip = false }),
		},
		orderList = { ["Top Thing"] = 1, ["Cam Thing"] = 2, ["Mine"] = 3 },
		configData = {},
		widgets = {},
		errorLog = {},
		errorCount = 0,
		enabled = {},
		disabled = {},
		EnableWidget = function(self, name)
			self.enabled[#self.enabled + 1] = name
		end,
		DisableWidget = function(self, name)
			self.disabled[#self.disabled + 1] = name
		end,
		SaveConfigData = function() end,
		profiling = {
			stats = {},
			subscribe = function() end,
			unsubscribe = function() end,
		},
	}
	local widget = {
		GetInfo = function()
			return { name = "Widget Selector" }
		end,
		widgetHandler = handler,
	}
	local env = SpecEnv.new({
		gl = {},
		WG = {},
		widget = widget,
		widgetHandler = handler,
		BAR = {
			I18N = function(_, params)
				return params and params.default or ""
			end,
		},
	})
	local model = SpecEnv.include(env, "luaui/Include/widget_selector/model.lua")
	model.searchText = function()
		return ""
	end
	model.onSetsChanged = function() end
	model.onCategoriesBuilt = function() end
	model.onContentChanged = function() end
	model.loadLabels()
	model.refreshContent()
	return model, handler, env
end

local function rowNames(model)
	local names = {}
	for i, row in ipairs(model.rows) do
		names[i] = row.name
	end
	return names
end

local function categoryKeys(model)
	local keys = {}
	for i, category in ipairs(model.categories) do
		keys[i] = category.key or "all"
	end
	return keys
end

describe("widget selector model", function()
	it("lists every widget but its own window, and what the window keeps off", function()
		local model = newModel()
		assert.is_nil(model.entryByName["Widget Selector"])
		assert.is_table(model.entryByName["Stand In"])

		model.hidden["Stand In"] = true
		model.refreshContent()
		assert.is_nil(model.entryByName["Stand In"])
	end)

	it("groups by filename prefix, what no prefix claims under other, and adds the views", function()
		local model = newModel()
		assert.equals("interface", model.entryByName["Top Thing"].group)
		assert.equals("camera", model.entryByName["Cam Thing"].group)
		assert.equals("other", model.entryByName["Mine"].group)
		assert.same({ "all", "changed", "local", "interface", "camera", "other" }, categoryKeys(model))
	end)

	it("narrows the rows by category and by what is switched on", function()
		local model = newModel()
		model.selectedCategory = "interface"
		model.rebuildRows()
		assert.same({ "Off Thing", "Top Thing" }, rowNames(model))

		model.filters.enabledOnly = true
		model.buildCategories()
		model.rebuildRows()
		assert.same({ "Top Thing" }, rowNames(model))
	end)

	it("forgets a selected category that is gone", function()
		local model = newModel()
		model.selectedCategory = "sound"
		model.refreshContent()
		assert.is_nil(model.selectedCategory)
	end)

	it("takes the ordering switches as either or", function()
		local model = newModel()
		model.filters.profiler = true
		model.toggleFilter("byOrder")
		model.toggleFilter("byLoad")
		assert.is_true(model.filters.byLoad)
		assert.is_false(model.filters.byOrder)
	end)

	it("orders by name without its case unless asked otherwise", function()
		local model = newModel()
		assert.equals("name", model.sort.key)
		assert.same({ "Cam Thing", "Mine", "Off Thing", "Stand In", "Top Thing" }, rowNames(model))
	end)

	it("orders by a column, the other way round on the second press, what has no value last", function()
		local model, handler = newModel()
		handler.widgets = {
			{ whInfo = { name = "Top Thing", layer = 5 } },
			{ whInfo = { name = "Cam Thing", layer = 0 } },
		}
		model.refreshContent()

		assert.is_true(model.pressSort("order"))
		model.rebuildRows()
		assert.is_false(model.sort.desc)
		assert.same({ "Top Thing", "Cam Thing", "Mine", "Off Thing", "Stand In" }, rowNames(model))
		model.pressSort("order")
		model.rebuildRows()
		assert.is_true(model.sort.desc)
		assert.same({ "Cam Thing", "Top Thing", "Mine", "Off Thing", "Stand In" }, rowNames(model))

		-- highest first on the first press: what runs, then what is off
		model.pressSort("state")
		model.rebuildRows()
		assert.is_true(model.sort.desc)
		assert.same({ "Cam Thing", "Mine", "Top Thing", "Off Thing", "Stand In" }, rowNames(model))

		model.pressSort("layer")
		model.rebuildRows()
		assert.same({ "Cam Thing", "Top Thing", "Mine", "Off Thing", "Stand In" }, rowNames(model))

		assert.is_false(model.pressSort("desc"))
		assert.equals("layer", model.sort.key)
	end)

	it("ranks a search until a heading is pressed, and again once the field is empty", function()
		local model = newModel()
		local typed = "thing"
		model.searchText = function()
			return typed
		end
		model.rebuildRows()
		assert.is_true(model.ranked)
		model.pressSort("name")
		model.rebuildRows()
		assert.is_false(model.ranked)
		assert.is_false(model.sort.desc)
		assert.same({ "Cam Thing", "Off Thing", "Top Thing" }, rowNames(model))
		typed = ""
		model.rebuildRows()
		assert.is_false(model.ranked)
		typed = "thing"
		model.rebuildRows()
		assert.is_true(model.ranked)
	end)

	it("maps Widget Selector's ordering switches onto the same order", function()
		local model = newModel()
		model.toggleFilter("byOrder")
		assert.equals("order", model.sort.key)
		assert.is_true(model.filters.byOrder)
		model.toggleFilter("byLayer")
		assert.equals("layer", model.sort.key)
		assert.is_false(model.filters.byOrder)
		model.toggleFilter("byLayer")
		assert.equals("name", model.sort.key)
		model.toggleFilter("byLoad")
		assert.equals("cpu", model.sort.key)
		assert.is_true(model.sort.desc)
		-- Cost off: the cost columns go, and an order by cost with them
		model.toggleFilter("profiler")
		assert.is_false(model.filters.profiler)
		assert.is_false(model.column.cpu.shown)
		assert.is_false(model.column.mem.shown)
		assert.equals("name", model.sort.key)
		assert.is_false(model.filters.byLoad)
		model.toggleFilter("profiler")
		assert.is_true(model.column.cpu.shown)
		assert.is_true(model.filters.profiler)
	end)

	it("leaves ordering and the cost columns to the header of a window that has one", function()
		local model = newModel()
		local function shown()
			local keys = {}
			for _, sw in ipairs(model.switches) do
				if model.switchShown(sw) then
					keys[#keys + 1] = sw.key
				end
			end
			return keys
		end
		assert.same({ "enabledOnly", "byOrder", "byLayer", "profiler", "byLoad" }, shown())
		model.headed = true
		assert.same({ "enabledOnly" }, shown())
	end)

	it("shows and hides columns: the order and the measuring follow", function()
		local model = newModel()
		model.setSort("mem", true)
		model.showColumn("mem")
		assert.is_false(model.column.mem.shown)
		assert.equals("name", model.sort.key)
		assert.is_true(model.filters.profiler)
		model.showColumn("cpu", false)
		assert.is_false(model.filters.profiler)
		model.showColumn("peak", true)
		assert.is_true(model.filters.profiler)
		-- (the switch and the name are not columns to hide)
		model.showColumn("state", false)
		model.showColumn("name", false)
		assert.is_true(model.column.state.shown)
		assert.is_true(model.column.name.shown)
		model.showColumn("author", true)
		model.resetColumns()
		for _, c in ipairs(model.columns) do
			assert.equals(c.default, c.shown)
		end
	end)

	it("counts the running widgets that use what a widget provides", function()
		local model, handler = newModel()
		handler.knownWidgets["Top Thing"].deps = { provides = { top = true }, uses = {}, guards = {} }
		handler.knownWidgets["Cam Thing"].deps = { provides = {}, uses = { top = true }, guards = {} }
		handler.knownWidgets["Mine"].deps = { provides = {}, uses = { top = true }, guards = { top = true } }
		handler.knownWidgets["Off Thing"].deps = { provides = {}, uses = { top = true }, guards = {} }
		model.refreshContent()
		assert.is_nil(model.entryByName["Top Thing"].users)
		model.showColumn("users", true)
		model.refreshContent()
		assert.equals(2, model.entryByName["Top Thing"].users)
		assert.is_nil(model.entryByName["Cam Thing"].users)
		assert.equals(#model.deps.users("Top Thing"), model.entryByName["Top Thing"].users)
	end)

	it("keeps the order and the columns in its saved config, for a window with a header", function()
		local model = newModel()
		model.headed = true
		model.showColumn("author", true)
		model.showColumn("mem", false)
		model.setSort("author", true)
		local saved = model.getConfigData()
		assert.equals("author", saved.sort)
		assert.is_true(saved.sortDesc)
		assert.is_true(saved.columns.author)
		assert.is_false(saved.columns.mem)
		assert.is_nil(saved.columns.name)
		assert.is_true(saved.profiler)

		local fresh = newModel()
		fresh.headed = true
		fresh.setConfigData(saved)
		assert.equals("author", fresh.sort.key)
		assert.is_true(fresh.sort.desc)
		assert.is_true(fresh.column.author.shown)
		assert.is_false(fresh.column.mem.shown)

		-- Widget Selector has no switch for that order: by name there, the columns kept for the other window
		local plain = newModel()
		plain.setConfigData(saved)
		assert.equals("name", plain.sort.key)
		assert.is_true(plain.column.author.shown)
		assert.is_true(plain.filters.profiler)
	end)

	it("reads a config from before there were columns", function()
		local model = newModel()
		model.headed = true
		model.setConfigData({ byLayer = true, profiler = false })
		assert.equals("layer", model.sort.key)
		assert.is_true(model.column.layer.shown)
		assert.is_false(model.column.cpu.shown)
		assert.is_false(model.filters.profiler)

		model.setConfigData({ byLoad = true })
		assert.equals("cpu", model.sort.key)
		assert.is_true(model.sort.desc)
		assert.is_true(model.filters.byLoad)

		-- By cost without the Cost column was never a state: by name
		local plain = newModel()
		plain.setConfigData({ byLoad = true, profiler = false })
		assert.equals("name", plain.sort.key)
		plain.setConfigData({ byOrder = true })
		assert.equals("order", plain.sort.key)
		assert.is_true(plain.filters.byOrder)
		assert.is_false(plain.column.order.shown)

		plain.setConfigData({ sort = "nonsense", sortDesc = "yes", columns = { cpu = "yes" } })
		assert.equals("name", plain.sort.key)
		assert.is_false(plain.sort.desc)
		assert.is_true(plain.column.cpu.shown)
	end)

	it("saves what is on as a set, and a set puts both halves back", function()
		local model, handler = newModel()
		model.saveSet("  mine  ")
		assert.equals("mine", model.pickedSet)
		assert.same({ ["Top Thing"] = true, ["Cam Thing"] = true, ["Mine"] = true }, model.sets[1].widgets)

		model.sets[1].widgets = { ["Off Thing"] = true, ["Mine"] = true }
		model.applySet("mine")
		assert.same({ "Off Thing" }, handler.enabled)
		table.sort(handler.disabled)
		assert.same({ "Cam Thing", "Top Thing" }, handler.disabled)
	end)

	it("keeps favourites and settings across its saved config", function()
		local model = newModel()
		model.fav.toggle("Top Thing")
		model.filters.enabledOnly = true
		model.saveSet("a")
		local saved = model.getConfigData()

		local fresh = newModel()
		fresh.setConfigData(saved)
		assert.is_true(fresh.fav.names["Top Thing"])
		assert.is_true(fresh.filters.enabledOnly)
		assert.equals("a", fresh.pickedSet)
		assert.equals("a", fresh.sets[1].name)
	end)

	it("takes nothing malformed from a saved config", function()
		local model = newModel()
		model.setConfigData({
			sets = { "no", { name = 1, widgets = {} }, { name = "ok", widgets = { [1] = true, a = true } } },
		})
		assert.equals(1, #model.sets)
		assert.same({ a = true }, model.sets[1].widgets)
	end)

	it("breaks a widget's cost down in the row's tooltip without padding the figures", function()
		local model, handler, env = newModel()
		local shown
		env.WG.tooltip = {
			getFontsize = function()
				return 14
			end,
			ShowTooltip = function(_, content)
				shown = content
			end,
		}
		model.font = {
			size = 14,
			WrapText = function(_, text)
				return text
			end,
			GetTextWidth = function(_, text)
				return #text
			end,
		}
		model.filters.profiler = true
		handler.profiling.callins = function()
			return { Update = { 0.25, 12.5 }, DrawScreen = { 1.5, 3 }, Idle = { 0.001, 0 } }
		end
		for _, row in ipairs(model.rows) do
			if row.name == "Top Thing" then
				model.showTooltip(row)
			end
		end

		local lines = {}
		for line in shown.note:gsub("\255...", ""):gmatch("[^\n]+") do
			lines[#lines + 1] = line
		end
		assert.equals("1.50% 3.0kB/s DrawScreen", lines[2])
		assert.equals("0.25% 12.5kB/s Update", lines[3])
		assert.is_truthy(lines[4]:find("^1%.75%% 15%.5kB/s "))
		assert.is_nil(lines[5])
	end)

	it("writes what a widget saved as a listing that loads back the same", function()
		local model, handler = newModel()
		handler.configData["Top Thing"] = { a = 1, list = { "x\ny", true }, ["odd key"] = {} }
		local lines = {}
		for _, line in ipairs(model.dataView.listing("Top Thing")) do
			local parts = {}
			for i, part in ipairs(line.parts) do
				parts[i] = part.s
			end
			lines[#lines + 1] = table.concat(parts)
		end
		local chunk = assert(loadstring(table.concat(lines, "\n")))
		assert.same(handler.configData["Top Thing"], chunk())
	end)
end)
