local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Waypoint Dragger queued construction", function()
	local widget ---@type table<string, any>
	local queue ---@type table[]
	local sent ---@type table[]
	local wg ---@type table<string, any>
	local shift, started, blocked
	local unitUnderCursor ---@type integer?
	local minimapUnit ---@type integer?
	local selected ---@type table[]
	local activeCommand ---@type integer?
	local mex, geo = { isMex = true }, { isGeo = true }

	local function build(id, tag, x, facing)
		return { id = -id, tag = tag, params = { x, 5, 64, facing or 1 }, options = { coded = 32 } }
	end

	local function loadWidget(hasOverlapCheck)
		widget, sent, queue = {}, {}, { build(1, 42, 128) }
		shift, started, blocked = true, false, false
		unitUnderCursor, minimapUnit, selected, activeCommand = nil, nil, {}, nil
		local env = SpecEnv.new({
			widget = widget,
			BAR = { Utilities = VFS.Include("common/springUtilities/buildFunctions.lua") },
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
			Game = { squareSize = 8 },
			UnitDefs = {
				{ extractsMetal = 0, xsize = 6, zsize = 12 },
				{ extractsMetal = 0.001, xsize = 8, zsize = 8 },
				{ needGeo = true, extractsMetal = 0, xsize = 10, zsize = 10 },
			},
			Spring = {
				GetMyTeamID = function()
					return 3
				end,
				GetModKeyState = function()
					return false, false, false, shift
				end,
				GetActiveCommand = function()
					if activeCommand then
						return 1, activeCommand
					end
					return 0
				end,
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
				TraceScreenRay = function(x, z, onlyCoords, useMinimap)
					if minimapUnit and useMinimap and not onlyCoords then
						return "unit", minimapUnit
					end
					if unitUnderCursor and not onlyCoords then
						return "unit", unitUnderCursor
					end
					return "ground", { x, 5, z }
				end,
				SelectUnitArray = function(units, append)
					selected[#selected + 1] = { units, append }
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
		if not hasOverlapCheck then
			env.Spring.TestBuildOrderOverlap = nil
		end
		wg = env.WG
		SpecEnv.include(env, "common/numberfunctions.lua")
		SpecEnv.include(env, "luaui/Widgets/unit_waypoint_dragger_2.lua")
		if widget.Initialize then
			widget:Initialize()
		end
	end

	before_each(function()
		loadWidget(true)
	end)

	local function drag(x, during)
		assert.is_true(widget:MousePress(128, 64, 1))
		widget:MouseMove(x, 64, 0, 0, 1)
		if during then
			during()
		end
		widget:MouseRelease(x, 64, 1)
	end

	it("grabs a rotated building by a corner and keeps that corner under the cursor", function()
		-- Facing east swaps the half-extents to 48 by 24. Grab 47 right and 23 above center.
		assert.is_true(widget:MousePress(175, 41, 1))
		widget:MouseMove(207, 57, 32, 16, 1)
		assert.same({ 1, 160, 5, 80, 1 }, (wg.WaypointDragger.GetBuildPreview()))
		widget:MouseRelease(207, 57, 1)
		assert.same({ { 7, 1, { 42, -1, 32, 160, 5, 80, 1 } }, { 7, 2, { 42 } } }, sent)
	end)

	it("uses the actual footprint for each facing and leaves nearby ground free", function()
		for facing = 0, 3 do
			queue[1] = build(1, 42, 128, facing)
			local dx, dz = 24, 48
			if facing == 1 or facing == 3 then
				dx, dz = 48, 24
			end
			assert.is_false(widget:MousePress(128 - dx - 1, 64, 1))
			assert.is_false(widget:MousePress(128, 64 + dz + 1, 1))
			assert.is_true(widget:MousePress(128 - dx, 64 + dz, 1))
			widget:MouseMove(128 - dx, 64 + dz, 0, 0, 1)
			widget:MouseRelease(128 - dx, 64 + dz, 1)
		end
		assert.same({}, sent)
	end)

	it("checks the moved mex center even if the grabbed edge leaves the spot", function()
		queue[1] = build(2, 42, 128)
		assert.is_true(widget:MousePress(159, 64, 1))
		widget:MouseMove(175, 64, 16, 0, 1)
		widget:MouseRelease(175, 64, 1)
		assert.same({ { 7, 1, { 42, -2, 32, 144, 5, 64, 1 } }, { 7, 2, { 42 } } }, sent)
	end)

	it("blocks overlaps but allows touching edges without the engine overlap check", function()
		loadWidget(false)
		queue[2] = build(1, 43, 505, 1) -- Snaps to 512, with a half-width of 48.
		drag(432)
		assert.same({}, sent)
		drag(416)
		assert.same({ { 7, 1, { 42, -1, 32, 416, 5, 64, 1 } }, { 7, 2, { 42 } } }, sent)
	end)

	it("reports every overlapping footprint and clears them when dragging back over the original", function()
		queue[2] = build(1, 43, 512, 0)
		queue[3] = build(2, 44, 512, 3)
		queue[3].params[3] = 96
		assert.is_true(widget:MousePress(128, 64, 1))
		widget:MouseMove(512, 64, 0, 0, 1)
		local _, _, conflict, overlaps = wg.WaypointDragger.GetBuildPreview()
		assert.is_true(conflict)
		assert.same({ { 1, 512, 5, 64, 0 }, { 2, 512, 5, 96, 3 } }, overlaps)
		widget:MouseMove(128, 64, 0, 0, 1)
		local _, _, ownConflict, ownOverlaps = wg.WaypointDragger.GetBuildPreview()
		assert.is_false(ownConflict)
		assert.is_nil(ownOverlaps)
	end)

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
		widget:MouseMove(134, 64, 0, 0, 1)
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

	it("clears a clamped geo preview when the drag is cancelled", function()
		queue[1] = build(3, 42, 128)
		assert.is_true(widget:MousePress(128, 64, 1))
		widget:MouseMove(512, 64, 0, 0, 1)
		local cmd, valid = wg.WaypointDragger.GetBuildPreview()
		assert.equal(144, cmd[2])
		assert.is_true(valid)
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
		it("clamps the " .. kind .. " preview and release to the original spot even over another spot", function()
			queue[1] = build(id, 42, 128)
			drag(512, function()
				local cmd, valid = wg.WaypointDragger.GetBuildPreview()
				assert.equal(144, cmd[2])
				assert.is_true(valid)
			end)
			assert.same({ { 7, 1, { 42, -id, 32, 144, 5, 64, 1 } }, { 7, 2, { 42 } } }, sent)
		end)
	end

	it("links a faint moving cursor ghost to a fixed preview and cleans up both shapes", function()
		local shapes = {}
		wg.DrawUnitShapeGL4 = function(_, x, _, z, _, alpha, _, _, _, handle)
			local id = handle or (alpha == 0.4 and 11 or 12)
			shapes[id] = { x, z, alpha }
			return id
		end
		wg.StopDrawUnitShapeGL4 = function(id)
			shapes[id] = nil
		end
		queue[1] = build(2, 42, 128)
		assert.is_true(widget:MousePress(128, 64, 1))
		widget:MouseMove(513, 64, 0, 0, 1)
		assert.same({ 512, 64, 0.4 }, shapes[11])
		assert.same({ 144, 64, 0.66 }, shapes[12])
		widget:MouseMove(545, 64, 0, 0, 1)
		assert.same({ 544, 64, 0.4 }, shapes[11])
		widget:MouseMove(144, 64, 0, 0, 1)
		assert.is_nil(shapes[11])
		assert.same({ 144, 64, 0.66 }, shapes[12])
		widget:MouseMove(513, 64, 0, 0, 1)
		widget:MouseRelease(513, 64, 1)
		assert.same({}, shapes)
	end)

	it("rejects a blocked mex placement at the edge of the spot", function()
		queue[1] = build(2, 42, 128)
		queue[2] = build(1, 43, 144)
		drag(512)
		assert.same({}, sent)
	end)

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

	it("takes a press that hardly moves as a click, which adds the unit under it to the selection", function()
		queue[1] = { id = 10, tag = 42, params = { 128, 5, 64 }, options = { coded = 32 } }
		drag(130)
		assert.same({}, sent)
		assert.same({}, selected)
		unitUnderCursor = 9
		drag(130)
		assert.same({}, sent)
		assert.same({ { { 9 }, true } }, selected)
		-- nothing is left of the click: the next drag moves the waypoint
		drag(173)
		assert.equal(2, #sent)
		assert.equal(1, #selected)
	end)

	it("takes a press on a queued building that hardly moves as a click too", function()
		queue[1] = build(1, 42, 134) -- a 2 px move would snap to another position
		unitUnderCursor = 9
		drag(130)
		assert.same({}, sent)
		assert.same({ { { 9 }, true } }, selected)
	end)

	it("leaves presses near waypoints and queued buildings to the active command", function()
		queue[2] = { id = 10, tag = 43, params = { 512, 5, 64 }, options = { coded = 32 } }
		for _, cmdID in ipairs({ 15, 90, -1 }) do
			activeCommand = cmdID
			assert.is_false(widget:MousePress(128, 64, 1))
			assert.is_false(widget:MousePress(512, 64, 1))
		end
		activeCommand = nil
		assert.is_true(widget:MousePress(512, 64, 1))
	end)

	it("selects the unit on the minimap, not the one hidden behind it", function()
		unitUnderCursor, minimapUnit = 9, 11
		queue[1] = { id = 10, tag = 42, params = { 128, 5, 64 }, options = { coded = 32 } }
		drag(128)
		assert.same({ { { 11 }, true } }, selected)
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
