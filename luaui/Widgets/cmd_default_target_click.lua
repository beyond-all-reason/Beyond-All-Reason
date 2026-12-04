local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Default Target Click",
		desc = "Applies the default right-click action to the target chosen on press.",
		layer = 10001, -- CustomFormations2 owns formation gestures first.
		enabled = true,
		handler = true,
	}
end

local click = require("luaui/Include/default_command_click")
---@type table<integer, boolean?>
local circleTypes = {
	[CMDTYPE.ICON_UNIT_OR_AREA] = true,
	[CMDTYPE.ICON_UNIT_FEATURE_OR_AREA] = true,
	[CMDTYPE.ICON_AREA] = true,
}
local circleThreshold = Spring.GetConfigInt("MouseDragCircleCommandThreshold", 4)
local boxThreshold = Spring.GetConfigInt("MouseDragBoxCommandThreshold", 16)
local frontThreshold = Spring.GetConfigInt("MouseDragFrontCommandThreshold", 30)
local press ---@type table?

function widget:SettingChanged(key)
	if key == "MouseDragCircleCommandThreshold" then
		circleThreshold = Spring.GetConfigInt(key, 4)
	elseif key == "MouseDragBoxCommandThreshold" then
		boxThreshold = Spring.GetConfigInt(key, 16)
	elseif key == "MouseDragFrontCommandThreshold" then
		frontThreshold = Spring.GetConfigInt(key, 30)
	end
end

---@param x integer
---@param y integer
function widget:MousePress(x, y, button)
	press = nil
	if button ~= 3 or Spring.GetSelectedUnitsCount() == 0 or Spring.GetSpectatingState() then
		return false
	end
	local _, active = Spring.GetActiveCommand()
	if active then
		return false
	end
	local minimap = Spring.IsAboveMiniMap(x, y)
	if minimap and Spring.GetConfigInt("MiniMapFullProxy", 0) ~= 1 then
		return false
	end
	if not minimap and widgetHandler:IsAbove(x, y) then
		return false
	end
	local index, id, kind = Spring.GetDefaultCommand()
	if not index or not kind then
		return false
	end
	local circle = circleTypes[kind]
	local box = kind == CMDTYPE.ICON_UNIT_OR_RECTANGLE
	local front = kind == CMDTYPE.ICON_FRONT and id == CMD.MOVE
	if
		not (
			circle
			or box
			or front
			or kind == CMDTYPE.ICON_UNIT
			or kind == CMDTYPE.ICON_UNIT_OR_MAP
			or kind == CMDTYPE.ICON_MAP
		)
	then
		return false
	end

	local threshold = (front and frontThreshold) or (circle and circleThreshold) or (box and boxThreshold) or math.huge
	local desc = Spring.GetActiveCmdDesc(index)
	local gesture = click.begin(x, y, threshold, desc)
	gesture.id, gesture.minimap, gesture.box, gesture.front = id, minimap, box, front
	local _, origin = Spring.TraceScreenRay(x, y, true, minimap, false, front)
	---@cast origin Position3D?
	if front then
		gesture.origin = origin
		if origin then
			---@type number[]
			gesture.params = { origin[1], origin[2], origin[3] }
		end
		press = gesture
		return true
	end
	local hit, target = Spring.TraceScreenRay(x, y, false, minimap)
	if
		hit == "unit"
		and type(target) == "number"
		and kind ~= CMDTYPE.ICON_MAP
		and kind ~= CMDTYPE.ICON_AREA
		and id ~= CMD.RESURRECT
	then
		gesture.unit, gesture.params = target, { target }
	elseif hit == "feature" and type(target) == "number" and kind == CMDTYPE.ICON_UNIT_FEATURE_OR_AREA then
		gesture.feature, gesture.params = target, { Game.maxUnits + target }
	elseif origin and (kind == CMDTYPE.ICON_MAP or kind == CMDTYPE.ICON_UNIT_OR_MAP) then
		gesture.params = { origin[1], origin[2], origin[3] }
	end
	if circle or box then
		gesture.origin = origin
		gesture.maxRadius = (desc and desc.params and #desc.params == 1 and tonumber(desc.params[1])) or 100000
	end
	press = gesture
	return true
end

local function dragParams(gesture, x, y)
	local a = gesture.origin
	if not a then
		return
	end
	local hit, b = Spring.TraceScreenRay(x, y, true, gesture.minimap, gesture.front, gesture.front, a[2])
	if not b then
		return
	end
	---@cast b [number, number, number, number?, number?, number?]
	if gesture.front then
		local bx, by, bz = b[1], b[2], b[3]
		if hit == "sky" then
			-- The last three ray coordinates intersect the horizontal plane through the press.
			local px, py, pz = b[4], b[5], b[6]
			if not px or not py or not pz or math.abs(py - a[2]) > 0.1 then
				return
			end
			bx, by, bz = px, py, pz
		end
		-- Recoil expects the centre of the front and its right endpoint.
		local cx, cz = (a[1] + bx) * 0.5, (a[3] + bz) * 0.5
		return { cx, Spring.GetGroundHeight(cx, cz), cz, bx, by, bz }
	end
	if gesture.box then
		return { a[1], a[2], a[3], b[1], b[2], b[3] }
	end
	local dx, dz = b[1] - a[1], b[3] - a[3]
	return { a[1], a[2], a[3], math.min(gesture.maxRadius, math.sqrt(dx * dx + dz * dz)) }
end

function widget:MouseMove(x, y)
	if press and click.isDrag(press, x, y) then
		press.preview = dragParams(press, x, y)
	end
end

function widget:DrawScreen()
	if press and widgetHandler.mouseOwner == self then
		Spring.SetMouseCursor(press.cursor, press.cursorScale)
	end
end

local function frontVertex(x, z)
	gl.Vertex(x, math.max(0, Spring.GetGroundHeight(x, z)) + 3, z)
end

local function drawFront(a, p)
	local dx, dz = p[4] - a[1], p[6] - a[3]
	local length = math.sqrt(dx * dx + dz * dz)
	if length == 0 then
		return
	end
	local steps = math.max(1, math.min(256, math.ceil(length / 32)))
	gl.Color(0.5, 1, 0.5, 1)
	gl.BeginEnd(GL.LINE_STRIP, function()
		for i = 0, steps do
			frontVertex(a[1] + dx * i / steps, a[3] + dz * i / steps)
		end
	end)
	local arrow = math.min(40, length / 4) / length
	dx, dz = dx * arrow, dz * arrow
	gl.BeginEnd(GL.TRIANGLES, function()
		frontVertex(p[1] - dx / 2, p[3] - dz / 2)
		frontVertex(p[1] + dz, p[3] - dx)
		frontVertex(p[1] + dx / 2, p[3] + dz / 2)
	end)
	gl.Color(1, 1, 1, 1)
end

function widget:DrawWorld()
	local gesture = press
	if not gesture or not gesture.preview then
		return
	end
	local p = gesture.preview
	if gesture.front then
		drawFront(gesture.origin, p)
	elseif gesture.box then
		gl.BeginEnd(GL.LINE_LOOP, function()
			gl.Vertex(p[1], p[2], p[3])
			gl.Vertex(p[4], Spring.GetGroundHeight(p[4], p[3]), p[3])
			gl.Vertex(p[4], p[5], p[6])
			gl.Vertex(p[1], Spring.GetGroundHeight(p[1], p[6]), p[6])
		end)
	else
		gl.DrawGroundCircle(p[1], p[2], p[3], p[4], 64)
	end
end

function widget:DrawInMiniMap(width, height)
	if not (press and press.preview) then
		return
	end
	-- Map world X/Z to the rotated minimap, centred on its midpoint.
	gl.PushMatrix()
	gl.Translate(width / 2, height / 2, 0)
	gl.Scale(width, height, 1)
	gl.Rotate(-math.deg(Spring.GetMiniMapRotation()), 0, 0, 1)
	gl.Scale(1 / Game.mapSizeX, -1 / Game.mapSizeZ, 0)
	gl.Rotate(-90, 1, 0, 0)
	gl.Translate(-Game.mapSizeX / 2, 0, -Game.mapSizeZ / 2)
	widget:DrawWorld()
	gl.PopMatrix()
end

function widget:MouseRelease(x, y, button)
	if button ~= 3 or not press then
		return false
	end
	local gesture = press
	press = nil
	if click.isDrag(gesture, x, y) then
		gesture.unit, gesture.feature = nil, nil
		gesture.params = dragParams(gesture, x, y)
		gesture.options = click.options()
	end
	click.issue(gesture, widgetHandler)
	return true
end

function widget:SelectionChanged()
	press = nil
end
