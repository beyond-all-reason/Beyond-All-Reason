local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Waypoint Dragger queued construction", function()
	local widget ---@type table<string, any>
	local queue ---@type table[]
	local sent ---@type table[]
	local wg ---@type table<string, any>
	local shift, started, blocked
	local mex, geo = { isMex = true }, { isGeo = true }

	local function build(id, tag, x)
		return { id = -id, tag = tag, params = { x, 5, 64, 1 }, options = { coded = 32 } }
	end

	before_each(function()
		widget, sent, queue = {}, {}, { build(1, 42, 128) }
		shift, started, blocked = true, false, false
		local env = SpecEnv.new({
			widget = widget,
			gl = {},
			CMD = {
				INSERT = 1,
				REMOVE = 2,
				MOVE = 10,
				PATROL = 15,
				FIGHT = 16,
				ATTACK = 20,
				AREA_ATTACK = 21,
				REPAIR = 40,
				LOAD_UNITS = 75,
				UNLOAD_UNITS = 81,
				RECLAIM = 90,
				RESTORE = 110,
				RESURRECT = 125,
				CAPTURE = 130,
			},
			GameCMD = { AREA_ATTACK_GROUND = 34923 },
			UnitDefs = { { extractsMetal = 0 }, { extractsMetal = 0.001 }, { needGeo = true, extractsMetal = 0 } },
			Spring = {
				GetMyTeamID = function()
					return 3
				end,
				GetModKeyState = function()
					return false, false, false, shift
				end,
				GetActiveCommand = function() end,
				GetSelectedUnits = function()
					return { 7 }
				end,
				GetUnitCommands = function(_, limit)
					if limit == -1 then
						return queue
					end
					return { unpack(queue, 1, math.min(#queue, limit)) }
				end,
				GetUnitIsBuilding = function()
					return started
				end,
				IsAboveMiniMap = function()
					return false
				end,
				WorldToScreenCoords = function(x, _, z)
					return x, z
				end,
				TraceScreenRay = function(x, z)
					return "ground", { x, 5, z }
				end,
				Pos2BuildPos = function(_, x, y, z)
					return math.floor(x / 16 + 0.5) * 16, y, z
				end,
				TestBuildOrder = function()
					return blocked and 0 or 2
				end,
				TestBuildOrderOverlap = function(a, b)
					return a[2] == b[2]
				end,
				GiveOrderToUnit = function(id, cmd, params)
					sent[#sent + 1] = { id, cmd, params }
					return true
				end,
			},
			WG = {
				resource_spot_builder = {
					SpotHasExtractor = function()
						return false
					end,
				},
				resource_spot_finder = {
					GetClosestMexSpot = function(x)
						if x == 128 then
							return mex
						end
						return {}
					end,
					GetClosestGeoSpot = function(x)
						if x == 128 then
							return geo
						end
						return {}
					end,
					GetBuildingPositions = function(spot, id)
						if (id == 2 and spot == mex) or (id == 3 and spot == geo) then
							return { { x = 128, z = 64 }, { x = 144, z = 64 } }
						end
						return { { x = 512, z = 64 } }
					end,
				},
			},
		})
		wg = env.WG
		SpecEnv.include(env, "common/numberfunctions.lua")
		SpecEnv.include(env, "luaui/Widgets/unit_waypoint_dragger_2.lua")
		if widget.Initialize then
			widget:Initialize()
		end
	end)

	local function drag(x, during)
		assert.is_true(widget:MousePress(128, 64, 1))
		widget:MouseMove(x, 64, 0, 0, 1)
		if during then
			during()
		end
		widget:MouseRelease(x, 64, 1)
	end

	it("previews the snapped ghost and reports only conflicts with other orders", function()
		local ghost
		wg.DrawUnitShapeGL4 = function(def, x, y, z, angle, _, team, _, _, handle)
			ghost = { def, x, y, z, angle, team, handle }
			return 25
		end
		wg.StopDrawUnitShapeGL4 = function(id)
			assert.equal(25, id)
			ghost = nil
		end
		queue[2] = build(1, 43, 512)
		assert.is_true(widget:MousePress(128, 64, 1))
		widget:MouseMove(130, 64, 0, 0, 1)
		local cmd, _, conflict = wg.WaypointDragger.GetBuildPreview()
		assert.same({ 1, 128, 5, 64, 1 }, cmd)
		assert.is_false(conflict)
		widget:MouseMove(510, 64, 0, 0, 1)
		assert.same({ 1, 512, 5, 64, math.pi / 2, 3, 25 }, ghost)
		assert.is_true(select(3, wg.WaypointDragger.GetBuildPreview()))
		widget:MouseRelease(510, 64, 1)
		assert.is_nil(ghost)
		assert.is_nil((wg.WaypointDragger.GetBuildPreview()))
		assert.same({}, sent)
	end)

	it("exposes invalid resource positions until the drag is cancelled", function()
		queue[1] = build(2, 42, 128)
		assert.is_true(widget:MousePress(128, 64, 1))
		widget:MouseMove(512, 64, 0, 0, 1)
		local cmd, valid = wg.WaypointDragger.GetBuildPreview()
		assert.equal(512, cmd[2])
		assert.is_false(valid)
		shift = false
		widget:Update(0)
		assert.is_nil((wg.WaypointDragger.GetBuildPreview()))
	end)

	it("anchors the replacement to its own tag beyond the first 20 orders, preserving facing and options", function()
		for i = 1, 21 do
			table.insert(queue, 1, { id = 5, tag = i, params = {} })
		end
		queue[#queue + 1] = build(1, 43, 512)
		drag(173)
		assert.same({ { 7, 1, { 42, -1, 32, 176, 5, 64, 1 } }, { 7, 2, { 42 } } }, sent)
	end)

	for _, id in ipairs({ 2, 3 }) do
		local kind = id == 2 and "mex" or "geo"
		it("keeps the " .. kind .. " on a full-yield tile of its original spot", function()
			queue[1] = build(id, 42, 128)
			drag(512)
			drag(160)
			assert.same({}, sent)
			drag(144)
			assert.same({ { 7, 1, { 42, -id, 32, 144, 5, 64, 1 } }, { 7, 2, { 42 } } }, sent)
		end)
	end

	it("moves only the closest queued building when two ghosts are close on screen", function()
		queue[2] = build(1, 43, 138)
		drag(176)
		assert.same({ { 7, 1, { 42, -1, 32, 176, 5, 64, 1 } }, { 7, 2, { 42 } } }, sent)
	end)

	it("still moves regular waypoints without build placement snapping", function()
		queue[1] = { id = 10, tag = 42, params = { 128, 5, 64 }, options = { coded = 32 } }
		drag(173)
		assert.same({ { 7, 1, { 42, 10, 32, 173, 5, 64 } }, { 7, 2, { 42 } } }, sent)
	end)

	it("leaves blocked or conflicting orders untouched", function()
		queue[2] = build(1, 43, 512)
		drag(512)
		drag(176, function()
			blocked = true
		end)
		assert.same({}, sent)
	end)

	it("cancels on Shift release, start of construction or disappearance of the original order", function()
		drag(176, function()
			shift = false
		end)
		shift = true
		drag(176, function()
			started = true
		end)
		started = false
		drag(176, function()
			queue = {}
		end)
		assert.same({}, sent)
	end)
end)
