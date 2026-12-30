--------------------------------------------------------------------------------
-- gui_emp_decloak_range.lua
-- v8: EMP + decloak range with main-pass opacity pulsating per prop
--------------------------------------------------------------------------------

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "EMP + decloak range",
		desc = "Shows the EMP range of selected spies, and the decloak range of selected units while they are cloaked",
		author = "[teh]decay, updated by ChatGPT + Maxie12",
		date = "01 August 2026",
		license = "The BSD License",
		layer = 0,
		version = 8,
		enabled = true,
	}
end

-- Localized functions for performance
local mathMax = math.max
local mathMin = math.min
local mathSin = math.sin
local mathPi = math.pi

--------------------------------------------------------------------------------
-- OPTIONS
--------------------------------------------------------------------------------
local fadeOnCameraDistance = true
local opacityMultiplier = 1.0
local fadeMultiplier = 1.2 -- lower value: fades out sooner
local circleDivs = 64 -- detail of range circle

-- pulse speeds (radians per second) for main-pass opacity
local pulseSpeedDecloak = mathPi * 0.75 -- one cycle every 2s for decloak
local pulseSpeedEMP = mathPi * 1.5 -- one cycle every 4s for EMP

-- opacity bounds for main-pass
local decloakAlphaMin = 0.25
local decloakAlphaMax = 0.85
local empAlphaMin = 0.15
local empAlphaMax = 0.6

--------------------------------------------------------------------------------
-- GLSL & Spring API LOCALS
--------------------------------------------------------------------------------
local glColor = gl.Color
local glLineWidth = gl.LineWidth
local glDepthTest = gl.DepthTest
local glDrawGroundCircle = gl.DrawGroundCircle

local spGetCameraPosition = Spring.GetCameraPosition
local spGetUnitPosition = Spring.GetUnitPosition
local spIsSphereInView = Spring.IsSphereInView
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitIsCloaked = Spring.GetUnitIsCloaked
local spGetGameSeconds = Spring.GetGameSeconds

--------------------------------------------------------------------------------
-- COMMAND CONSTANTS
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- GAME STATE
--------------------------------------------------------------------------------
local chobbyInterface
local selectedProps = {} -- [unitID] = { decloakDist, empRadius }, only selected units with a range to draw
local drawing = true -- the DrawWorldPreUnit callin is in use, as it is when the widget loads

--------------------------------------------------------------------------------
-- DETECT CLOAKABLE UNITS AND SPIES, AND THEIR RADII
--------------------------------------------------------------------------------
local lower = string.lower
local rangeProps = {} -- [unitDefID] = { decloakDist, empRadius }
for udid, ud in pairs(UnitDefs) do
	local name = ud.name:lower()
	local decloakDist = ud.canCloak and ud.decloakDistance or 0
	local empRadius = 0
	if name:find("spy") or name:find("armamex") then
		-- spy's EMP radius from its self-destruct weapon
		local wdef = WeaponDefNames[lower(ud.selfDExplosion)]
		if wdef then
			empRadius = WeaponDefs[wdef.id].damageAreaOfEffect
		end
	end
	if decloakDist > 0 or empRadius > 0 then
		rangeProps[udid] = { decloakDist, empRadius }
	end
end

--------------------------------------------------------------------------------
-- SELECTION TRACKING
--------------------------------------------------------------------------------
function widget:SelectionChanged(sel)
	selectedProps = {}
	for i = 1, #sel do
		local unitDefID = spGetUnitDefID(sel[i])
		selectedProps[sel[i]] = unitDefID and rangeProps[unitDefID]
	end
	local hasRanges = next(selectedProps) ~= nil
	if hasRanges == drawing then
		return
	end
	drawing = hasRanges
	if drawing then
		widgetHandler:UpdateCallIn("DrawWorldPreUnit")
	else
		widgetHandler:RemoveCallIn("DrawWorldPreUnit")
	end
end

function widget:Initialize()
	widget:SelectionChanged(Spring.GetSelectedUnits())
end

function widget:RecvLuaMsg(msg)
	if msg:sub(1, 18) == "LobbyOverlayActive" then
		chobbyInterface = (msg:sub(1, 19) == "LobbyOverlayActive1")
	end
end

--------------------------------------------------------------------------------
-- DRAWING
--------------------------------------------------------------------------------
function widget:DrawWorldPreUnit()
	if chobbyInterface or Spring.IsGUIHidden() then
		return
	end

	local camX, camY, camZ = spGetCameraPosition()
	glDepthTest(true)

	-- current time for pulses
	local t = spGetGameSeconds()
	local pulseD = (mathSin(t * pulseSpeedDecloak) + 1) * 0.5
	local pulseE = (mathSin(t * pulseSpeedEMP) + 1) * 0.5

	for unitID, prop in pairs(selectedProps) do
		local dx, dy, dz = spGetUnitPosition(unitID)
		local maxRad = mathMax(prop[1], prop[2])
		if dx and spIsSphereInView(dx, dy, dz, maxRad) then
			local distToCam = ((camX - dx) ^ 2 + (camY - dy) ^ 2 + (camZ - dz) ^ 2) ^ 0.5
			local alphaScale = fadeOnCameraDistance and mathMin(1, (1100 / distToCam) * fadeMultiplier) or 1
			if alphaScale > 0.15 then
				local cloaked = spGetUnitIsCloaked(unitID) == true

				-- main pass with opacity pulses
				local lw = mathMax(1.5, 2.5 - mathMin(2, distToCam / 2000))
				glLineWidth(lw)
				if prop[1] > 0 and cloaked then
					local r = 0.09 * pulseE + 0.8 * (1 - pulseE)
					local g = 0.09 * pulseE + 0.8 * (1 - pulseE)
					local b = 0.09 * pulseE + 0.8 * (1 - pulseE)
					local alpha = decloakAlphaMin * (1 - pulseD) + decloakAlphaMax * pulseD
					glColor(r, g, b, alpha * alphaScale * opacityMultiplier)
					glDrawGroundCircle(dx, dy, dz, prop[1], circleDivs)
				end
				if prop[2] > 0 then
					local r = 0.7 * pulseE + 0.6 * (1 - pulseE)
					local g = 0.7 * pulseE + 0.6 * (1 - pulseE)
					local b = 1.0
					local alpha = empAlphaMin * (1 - pulseE) + empAlphaMax * pulseE
					glColor(r, g, b, alpha * alphaScale * opacityMultiplier)
					glDrawGroundCircle(dx, dy, dz, prop[2], circleDivs)
				end
			end
		end
	end

	glDepthTest(false)
end
