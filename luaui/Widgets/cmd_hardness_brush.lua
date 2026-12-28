local widget = widget ---@type table
local gl = gl ---@type any
local Spring = Spring ---@type any

function widget:GetInfo()
	return {
		name = "Hardness Brush",
		desc = "Paints how hard the ground is: explosions dig no craters into hard ground",
		author = "PtaQ",
		date = "2026-12-25",
		license = "GNU GPL, v2 or later",
		layer = 1000001,
		enabled = false,
	}
end

-- The levels are kept here as fractions of 0 to 16 and sent whole to
-- luarules/gadgets/map_terrain_hardness.lua, which hardens the ground.

local BrushShapes = require("common/brush_shapes")
local WorldTool = require("luaui/Include/tf_world_tool")
local CellRuns = VFS.Include("common/luaUtilities/cell_runs.lua")

local HEADER = "$tf_hard$$c$"
local LEVELS_GLOBAL = "TerrainHardnessLevels"
local LEVELS = 16
local CELL = 16
local CELLS_X = math.floor(Game.mapSizeX / CELL)
local CELLS_Z = math.floor(Game.mapSizeZ / CELL)
local CELL_COUNT = CELLS_X * CELLS_Z

local MIN_RADIUS, MAX_RADIUS, RADIUS_STEP = 16, 2000, 8
local STROKE_SECONDS = 0.033
local SMOOTH_SHARE = 0.35 -- how far one SMOOTH dab goes toward the mean round a cell
local SMOOTH_REACH = 5 -- cells; each dab looks another distance away, up to this
local MAX_HISTORY = 50
local RUNS_PER_MESSAGE = 600
local KEY_ESCAPE, KEY_SPACE, KEY_Z = 27, 32, 122
local SHAPES = { circle = true, square = true, hexagon = true, octagon = true, triangle = true }

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

local active = false
local subMode = "paint" -- "paint", "smooth" or "erase"
local strength = 1 ---@type number the hardness painted, 0 to 1
local softEdge = 0.5 ---@type number the outer share of the brush that is gradient
local radius = 300 ---@type number
local lastActiveCmd ---@type integer?

local levels = {} ---@type table<integer, number?>
local known = false -- the game has said what is hard already, or a project has set it
local dirty = {} ---@type table<integer, boolean?> cells whose colour is not drawn yet
local anyDirty = false

local stroke ---@type table<integer, number>? cell -> its level before
local strokeButton = 0
local sinceDab = 0
local reach = 1
local undoStack = {} ---@type table[] { [cell] = { before, after } }
local redoStack = {} ---@type table[]

local function clamp(value, low, high)
	return max(low, min(high, value))
end

local function whole(level)
	return floor((level or 0) + 0.5)
end

----------------------------------------------------------------
-- The levels
----------------------------------------------------------------

--- Sends cells to the game, neighbours of one level as one run.
local function send(cells)
	local list = {} ---@type any[]
	for index in pairs(cells) do
		list[#list + 1] = index
	end
	table.sort(list)
	local runs = {}
	local function flush()
		if #runs > 0 then
			Spring.SendLuaRulesMsg(HEADER .. "= " .. table.concat(runs, " "))
			runs = {}
		end
	end
	local i = 1
	while i <= #list do
		local first, level = list[i], whole(levels[list[i]])
		local last = i
		while list[last + 1] == list[last] + 1 and whole(levels[list[last + 1]]) == level do
			last = last + 1
		end
		runs[#runs + 1] = string.format("%d %d %d", first, last - i + 1, level)
		if #runs >= RUNS_PER_MESSAGE then
			flush()
		end
		i = last + 1
	end
	flush()
end

local function setLevel(index, level)
	levels[index] = level > 0 and level or nil
	dirty[index] = true
	anyDirty = true
end

--- The mean level of a cell and the eight round it, `reach` cells away.
local function meanAround(index)
	local cx, cz = index % CELLS_X, floor(index / CELLS_X)
	local sum = 0 ---@type number
	local count = 0
	for z = cz - reach, cz + reach, reach do
		for x = cx - reach, cx + reach, reach do
			if x >= 0 and z >= 0 and x < CELLS_X and z < CELLS_Z then
				sum = sum + (levels[z * CELLS_X + x] or 0)
				count = count + 1
			end
		end
	end
	return sum / count
end

--- What one dab makes of a cell: `share` is 1 in the brush's core and falls to 0 at its edge.
local function dabbed(index, share, removing)
	local before = levels[index] or 0
	if subMode == "smooth" then
		return before + (meanAround(index) - before) * share * SMOOTH_SHARE
	elseif removing then
		return min(before, LEVELS * (1 - share * strength))
	end
	return max(before, LEVELS * share * strength)
end

local function dab(worldX, worldZ, shape, rotation, removing, changed)
	local reachX, reachZ = BrushShapes.extent(radius, rotation, 1)
	local results = {}
	for cz = max(0, floor((worldZ - reachZ) / CELL)), min(CELLS_Z - 1, floor((worldZ + reachZ) / CELL)) do
		for cx = max(0, floor((worldX - reachX) / CELL)), min(CELLS_X - 1, floor((worldX + reachX) / CELL)) do
			local dx, dz = (cx + 0.5) * CELL - worldX, (cz + 0.5) * CELL - worldZ
			local inside, distance = BrushShapes.isInside(dx, dz, radius, shape, rotation, 1)
			if inside then
				local share = 1 ---@type number
				if softEdge > 0 then
					share = min(1, (1 - distance) / softEdge)
				end
				local index = cz * CELLS_X + cx
				results[index] = dabbed(index, share, removing)
			end
		end
	end
	-- After the whole dab is worked out, so SMOOTH reads no cell it has changed.
	for index, level in pairs(results) do
		local before = levels[index] or 0
		if level ~= before then
			if stroke and not stroke[index] then
				stroke[index] = before
			end
			setLevel(index, level)
			if whole(level) ~= whole(before) then
				changed[index] = true
			end
		end
	end
end

local function brushTurn()
	local brush = WG.TerraformBrush and WG.TerraformBrush.getState and WG.TerraformBrush.getState() ---@type table?
	local shape = brush and SHAPES[brush.shape] and brush.shape or "circle"
	return shape, brush and brush.rotationDeg or 0
end

local function dabAt(worldX, worldZ, removing)
	local shape, rotation = brushTurn()
	local brush = WG.TerraformBrush ---@type table?
	if brush and brush.snapWorld then
		worldX, worldZ = brush.snapWorld(worldX, worldZ, rotation)
	end
	local places = brush and brush.getSymmetricPositions and brush.getSymmetricPositions(worldX, worldZ, rotation)
	if not places or #places == 0 then
		places = { { x = worldX, z = worldZ, rot = rotation } }
	end
	reach = reach % SMOOTH_REACH + 1
	local changed = {}
	for _, place in ipairs(places) do
		dab(place.x, place.z, shape, place.rot or rotation, removing, changed)
	end
	send(changed)
end

----------------------------------------------------------------
-- Undo
----------------------------------------------------------------

--- The project has unsaved changes.
local function markDirty()
	local project = WG.MapProject ---@type table?
	if project and project.markDirty then
		project.markDirty()
	end
end

local function record(before)
	local edit = {}
	for index, level in pairs(before) do
		local after = levels[index] or 0
		if after ~= level then
			edit[index] = { level, after }
		end
	end
	if next(edit) then
		undoStack[#undoStack + 1] = edit
		if #undoStack > MAX_HISTORY then
			table.remove(undoStack, 1)
		end
		redoStack = {}
		markDirty()
	end
end

local function endStroke()
	if stroke then
		record(stroke)
		stroke = nil
	end
end

local function replay(from, to, which)
	local edit = table.remove(from)
	if not edit then
		return false
	end
	for index, change in pairs(edit) do
		setLevel(index, change[which])
	end
	send(edit)
	to[#to + 1] = edit
	markDirty()
	return true
end

local function mayEdit()
	return known and Spring.IsCheatingEnabled()
end

local function undo()
	if not mayEdit() then
		return false
	end
	endStroke()
	return replay(undoStack, redoStack, 1)
end

local function redo()
	if not mayEdit() then
		return false
	end
	endStroke()
	return replay(redoStack, undoStack, 2)
end

local function undoToIndex(index)
	while #undoStack > index and undo() do
	end
	while #undoStack < index and redo() do
	end
end

----------------------------------------------------------------
-- The whole mask
----------------------------------------------------------------

local function readRuns(runs)
	for index in pairs(levels) do
		setLevel(index, 0)
	end
	CellRuns.each(runs, CELL_COUNT, setLevel)
end

--- The game's answer. A mask set meanwhile is newer.
local function readGame(runs)
	if not known then
		known = true
		readRuns(runs)
	end
end

--- The mask as text (cell_runs.lua), "" on soft ground; nil while the game has not said.
---@return string?
local function getRuns()
	if not known then
		return nil
	end
	local rounded = {}
	for index, level in pairs(levels) do
		rounded[index] = whole(level)
	end
	return CellRuns.encode(rounded, CELL_COUNT)
end

--- A mask from a map project; the undo history goes with the old one.
local function setRuns(runs)
	Spring.SendLuaRulesMsg(HEADER .. "c")
	known = true
	readRuns(runs)
	send(levels)
	undoStack, redoStack = {}, {}
end

local function clearAll()
	if not mayEdit() then
		return
	end
	endStroke()
	local before = table.copy(levels)
	for index in pairs(before) do
		setLevel(index, 0)
	end
	Spring.SendLuaRulesMsg(HEADER .. "c")
	record(before)
end

----------------------------------------------------------------
-- The overlay: a colour per cell in a texture, laid over the ground
----------------------------------------------------------------

local overlay ---@type any nil until first drawn, false when it cannot be

--- Soft ground is clear; amber through to red is harder.
local function colourOf(level)
	local share = whole(level) / LEVELS
	return 1, 0.8 - 0.65 * share, 0.2 - 0.1 * share, 0.65 * share
end

local function makeOverlay()
	local texture = gl.CreateTexture(CELLS_X, CELLS_Z, {
		min_filter = GL.LINEAR,
		mag_filter = GL.LINEAR,
		wrap_s = GL.CLAMP_TO_EDGE,
		wrap_t = GL.CLAMP_TO_EDGE,
		fbo = true,
	})
	local shader = gl.LuaShader.CheckShaderUpdates({
		vssrcpath = "LuaUI/Shaders/terraform_image_overlay.vert.glsl",
		fssrcpath = "LuaUI/Shaders/terraform_image_overlay.frag.glsl",
		uniformInt = { mapDepths = 0, overlayTex = 1 },
		uniformFloat = { params1 = { 1, 1, 0, 0 }, params2 = { 1, 1, 0, 0 } },
		shaderName = "Hardness Overlay",
		shaderConfig = {},
	}, 0)
	if not (texture and shader) then
		return false
	end
	gl.RenderToTexture(texture, gl.Clear, GL.COLOR_BUFFER_BIT, 0, 0, 0, 0)
	local vao = gl.InstanceVBOTable.MakeTexRectVAO()
	return { texture = texture, shader = shader, vao = vao }
end

local function paintDirty()
	gl.Blending(false)
	for index in pairs(dirty) do
		local cx, cz = index % CELLS_X, floor(index / CELLS_X)
		gl.Color(colourOf(levels[index] or 0))
		gl.Rect(cx / CELLS_X * 2 - 1, cz / CELLS_Z * 2 - 1, (cx + 1) / CELLS_X * 2 - 1, (cz + 1) / CELLS_Z * 2 - 1)
	end
	gl.Color(1, 1, 1, 1)
	gl.Blending(true)
end

function widget:DrawWorldPreUnit()
	if not active then
		return
	end
	if overlay == nil then
		overlay = makeOverlay()
	end
	if not overlay then
		return
	end
	if anyDirty then
		gl.RenderToTexture(overlay.texture, paintDirty)
		dirty, anyDirty = {}, false
	end
	gl.Texture(0, "$map_gbuffer_zvaltex")
	gl.Texture(1, overlay.texture)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	gl.Culling(false)
	gl.DepthTest(false)
	gl.DepthMask(false)
	overlay.shader:Activate()
	overlay.shader:SetUniform("params1", 1, 1, 0, 0)
	overlay.shader:SetUniform("params2", 1, 1, 0, 0)
	overlay.vao:DrawArrays(GL.TRIANGLES)
	overlay.shader:Deactivate()
	gl.Texture(0, false)
	gl.Texture(1, false)
	gl.DepthTest(true)
end

----------------------------------------------------------------
-- The hand
----------------------------------------------------------------

local function setRadius(value)
	radius = clamp(floor(value + 0.5), MIN_RADIUS, MAX_RADIUS)
end

local function setStrength(value)
	strength = clamp(value, 1 / LEVELS, 1)
end

local function setSoftEdge(value)
	softEdge = clamp(value, 0, 1)
end

local function askGame()
	if not known then
		Spring.SendLuaRulesMsg(HEADER .. "?")
	end
end

local function activate(mode)
	askGame()
	active = true
	subMode = mode or subMode
	local _, cmdID = Spring.GetActiveCommand()
	lastActiveCmd = cmdID
end

local function deactivate()
	endStroke()
	active = false
end

--- Another tool switched on by its key or by code takes over.
local function yields()
	for _, name in ipairs({
		"TerraformBrush",
		"FeaturePlacer",
		"WeatherBrush",
		"SplatPainter",
		"MetalBrush",
		"GrassBrush",
		"SurfacePainter",
	}) do
		local tool = WG[name] ---@type table?
		local state = tool and tool.getState and tool.getState()
		if state and state.active then
			deactivate()
			return true
		end
	end
	return false
end

function widget:MousePress(_, _, button)
	if not active or yields() or not mayEdit() or (button ~= 1 and button ~= 3) then
		return false
	end
	local brush = WG.TerraformBrush and WG.TerraformBrush.getState and WG.TerraformBrush.getState() ---@type table?
	if brush and brush.measureActive then
		return false
	end
	if brush and brush.symmetryActive then
		if brush.symmetryPlacingOrigin or brush.symmetryHoveringOrigin or brush.symmetryDraggingOrigin then
			return false
		end
	end
	local worldX, worldZ = WorldTool.cursor(radius, WorldTool.groundCursor)
	if not worldX then
		return false
	end
	stroke, strokeButton, sinceDab = {}, button, 0
	dabAt(worldX, worldZ, button == 3 or subMode == "erase")
	return true
end

function widget:MouseRelease(_, _, button)
	if stroke and button == strokeButton then
		endStroke()
	end
end

function widget:Update(dt)
	if not active or yields() then
		return
	end
	-- An order picked in the game's own menu ends the tool.
	local _, cmdID = Spring.GetActiveCommand()
	if cmdID and cmdID ~= lastActiveCmd then
		lastActiveCmd = cmdID
		deactivate()
		return
	end
	lastActiveCmd = cmdID
	sinceDab = sinceDab + dt
	if not stroke or sinceDab < STROKE_SECONDS then
		return
	end
	sinceDab = 0
	local worldX, worldZ = WorldTool.cursor(radius, WorldTool.groundCursor)
	if worldX then
		dabAt(worldX, worldZ, strokeButton == 3 or subMode == "erase")
	end
end

---@return boolean
function widget:MouseWheel(up)
	if not active or yields() then
		return false
	end
	local alt, ctrl, _, shift = Spring.GetModKeyState()
	local sign = up and 1 or -1
	if alt then
		local brush = WG.TerraformBrush ---@type table?
		local state = brush and brush.getState and brush.getState()
		if brush and brush.rotate then
			brush.rotate(sign * (state and state.angleSnap and state.angleSnapStep or 3))
		end
	elseif shift then
		setSoftEdge(softEdge + sign * 0.05)
	elseif Spring.GetKeyState(KEY_SPACE) then
		setStrength(strength + sign / LEVELS)
	elseif ctrl then
		setRadius(radius + sign * RADIUS_STEP)
	else
		return false
	end
	return true
end

function widget:KeyPress(key, mods)
	if not active then
		return false
	end
	if key == KEY_ESCAPE then
		deactivate()
		return true
	elseif key == KEY_Z and mods.ctrl then
		if mods.shift then
			redo()
		else
			undo()
		end
		return true
	end
	return false
end

function widget:CommandNotify()
	if active then
		deactivate()
	end
	return false
end

function widget:DrawWorld()
	if not active or yields() then
		return
	end
	local worldX, worldZ, fade = WorldTool.cursor(radius, WorldTool.groundCursor)
	if not worldX then
		return
	end
	local shape, rotation = brushTurn()
	local brush = WG.TerraformBrush ---@type table?
	if brush and brush.snapWorld then
		worldX, worldZ = brush.snapWorld(worldX, worldZ, rotation)
	end
	local removing = subMode == "erase" or strokeButton == 3 and stroke ~= nil
	local r, g, b = 0.99, 0.75, 0.3
	if removing then
		r, g, b = 1, 0.3, 0.3
	elseif subMode == "smooth" then
		r, g, b = 0.4, 0.8, 1
	end
	gl.LineWidth(2)
	gl.Color(r, g, b, 0.85 * fade)
	WorldTool.drawShape(shape, worldX, worldZ, radius, rotation, 1, 2, 1, 48)
	-- Where the full strength ends and the gradient begins.
	if softEdge > 0 and softEdge < 1 then
		gl.Color(r, g, b, 0.4 * fade)
		WorldTool.drawShape(shape, worldX, worldZ, radius * (1 - softEdge), rotation, 1, 2, 1, 48)
	end
	gl.Color(1, 1, 1, 1)
	gl.LineWidth(1)
end

----------------------------------------------------------------

function widget:Initialize()
	WG.HardnessBrush = {
		activate = activate,
		deactivate = deactivate,
		getState = function()
			return {
				active = active,
				subMode = subMode,
				strength = strength,
				softEdge = softEdge,
				radius = radius,
				historyIndex = #undoStack,
				historyMax = #undoStack + #redoStack,
			}
		end,
		setSubMode = function(mode)
			subMode = mode
		end,
		setStrength = setStrength,
		setSoftEdge = setSoftEdge,
		setRadius = setRadius,
		undo = undo,
		redo = redo,
		undoToIndex = undoToIndex,
		clearAll = clearAll,
		getRuns = getRuns,
		setRuns = setRuns,
		--- For the harness: one dab as a click makes it, one undo step.
		dabAt = function(worldX, worldZ, removing)
			stroke = {}
			dabAt(worldX, worldZ, removing == true)
			endStroke()
		end,
	}
	-- What the ground has already: from the map's file, or from before a reload.
	widgetHandler:RegisterGlobal(LEVELS_GLOBAL, readGame)
	askGame()
end

function widget:Shutdown()
	WG.HardnessBrush = nil
	widgetHandler:DeregisterGlobal(LEVELS_GLOBAL)
	if overlay then
		gl.DeleteTexture(overlay.texture)
		overlay.shader:Finalize()
	end
end
