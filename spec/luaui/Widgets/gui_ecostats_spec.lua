local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("Ecostats", function()
	---@type any, any, any, any, any, any, any, any, any, any, any
	local widget, wg, fullView, hidden, now, frame, deadTeams, startPositions, cameraTargets, blurs, tooltips

	local noop = function() end
	local function nilOr(value)
		return function()
			return value
		end
	end

	-- one team per allyteam; the gaia team comes last
	local function load(allyTeams, config)
		widget, fullView, hidden, now, frame, deadTeams, startPositions = {}, true, false, 100, 0, {}, {}
		cameraTargets, blurs, tooltips = {}, {}, {}
		local font = setmetatable({}, { __index = nilOr(noop) })
		wg = {
			fonts = { getFont = nilOr(font) },
			FlowUI = { Draw = { RectRound = noop, Element = noop } },
			guishader = {
				InsertDlist = function(_, name)
					blurs[name] = true
				end,
				DeleteDlist = function(name)
					blurs[name] = nil
				end,
			},
			tooltip = {
				AddTooltip = function(name)
					tooltips[name] = true
				end,
				RemoveTooltip = function(name)
					tooltips[name] = nil
				end,
			},
		}
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = { AddAction = noop, RemoveAction = noop },
			UnitDefs = {},
			WG = wg,
			GL = {},
			BAR = {
				I18N = function(key)
					return key
				end,
				Utilities = { Gametype = { IsFFA = nilOr(false) } },
			},
			os = {
				clock = function()
					return now
				end,
			},
			math = {
				isInRect = function(x, y, left, bottom, right, top)
					return x >= left and x <= right and y >= bottom and y <= top
				end,
				clamp = function(value, low, high)
					return math.max(low, math.min(high, value))
				end,
			},
			string = { formatSI = tostring },
			gl = setmetatable({
				GetViewSizes = function()
					return 1920, 1080
				end,
				CreateTexture = nilOr("texture"),
				CreateList = nilOr(1),
				R2tHelper = {
					BlendTexRect = noop,
					RenderInRect = noop,
					RenderToTexture = function(_, draw)
						draw()
					end,
				},
			}, { __index = nilOr(noop) }),
			Spring = {
				GetGameFrame = function()
					return frame
				end,
				GetGameSeconds = function()
					return frame / 30
				end,
				GetGameSpeed = nilOr(1),
				GetLocalTeamID = nilOr(0),
				GetLocalAllyTeamID = nilOr(0),
				GetLocalPlayerID = nilOr(0),
				GetGaiaTeamID = nilOr(allyTeams),
				IsReplay = nilOr(false),
				GetSpectatingState = function()
					return true, fullView
				end,
				GetViewGeometry = function()
					return 1920, 1080
				end,
				GetConfigFloat = nilOr(1),
				GetMouseState = function()
					return 0, 0
				end,
				SetMouseCursor = noop,
				GetAllyTeamList = function()
					local list = {}
					for i = 0, allyTeams do
						list[i + 1] = i
					end
					return list
				end,
				GetTeamList = function(allyTeamID)
					if allyTeamID then
						return { allyTeamID }
					end
					local list = {}
					for i = 0, allyTeams do
						list[i + 1] = i
					end
					return list
				end,
				GetTeamInfo = function(teamID)
					return teamID, teamID, deadTeams[teamID] == true, false, "", teamID
				end,
				GetPlayerInfo = function(playerID)
					return "player" .. playerID, true, false
				end,
				GetTeamColor = function()
					return 1, 1, 1
				end,
				GetTeamResources = function()
					return 500, 1000, 0, 10
				end,
				GetTeamUnitCount = nilOr(1),
				GetTeamUnitDefCount = nilOr(0),
				GetTeamUnitsByDefs = function()
					return {}
				end,
				GetTeamStartPosition = function(teamID)
					local position = startPositions[teamID]
					if position then
						return position[1], 0, position[2], true
					end
					return 0, 0, 0, false
				end,
				GetGroundHeight = nilOr(0),
				GetCameraState = function()
					return {}
				end,
				SetCameraState = function(state)
					cameraTargets[#cameraTargets + 1] = { state.px, state.pz }
				end,
				SetCameraTarget = function(x, _, z)
					cameraTargets[#cameraTargets + 1] = { x, z }
				end,
				IsGUIHidden = function()
					return hidden
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_ecostats.lua")
		if config then
			widget:SetConfigData(config)
		end
		widget:Initialize()
		frame = 30
	end

	local function draw()
		for _ = 1, 3 do
			now = now + 1
			widget:Update(1)
			widget:DrawScreen()
		end
	end

	-- how much height swallows clicks, at the given distance from the right screen edge
	local function clickableHeight(fromRight)
		local height = 0
		for y = 0, 1080 do
			if widget:MousePress(1920 - fromRight, y, 1) then
				height = height + 1
			end
		end
		return height
	end

	-- the camera moves of clicking every badge once
	local function clickBadges()
		cameraTargets = {}
		for y = 1080, 900, -1 do
			for x = 1700, 1920 do
				widget:MousePress(x, y, 1)
			end
		end
		return cameraTargets
	end

	it("keeps the settings that were turned off", function()
		load(2, { cfgResText2 = false, cfgTrackReclaim = false })
		assert.is_false(widget:GetConfigData().cfgResText2)
		assert.is_false(widget:GetConfigData().cfgTrackReclaim)
		load(2, {})
		assert.is_true(widget:GetConfigData().cfgResText2)
		assert.is_true(widget:GetConfigData().cfgTrackReclaim)
	end)

	it("takes its blur and tooltips away when full view is turned off, and brings them back", function()
		load(2)
		draw()
		assert.is_not_nil(next(blurs))
		assert.is_not_nil(next(tooltips))
		fullView = false
		widget:PlayerChanged(0)
		draw()
		assert.are.same({}, blurs)
		assert.are.same({}, tooltips)
		fullView = true
		widget:PlayerChanged(0)
		draw()
		assert.is_not_nil(next(blurs))
		assert.is_not_nil(next(tooltips))
	end)

	it("moves the camera to the start position chosen after loading, and nowhere without one", function()
		load(2)
		draw()
		assert.are.same({}, clickBadges())
		startPositions = { [0] = { 100, 200 }, { 0, 300 } }
		local visited = {}
		for _, target in ipairs(clickBadges()) do
			visited[target[1] .. "," .. target[2]] = true
		end
		assert.are.same({ ["100,200"] = true, ["0,300"] = true }, visited)
	end)

	it("takes clicks only on the rows of living allyteams", function()
		load(4)
		draw()
		local all = clickableHeight(20)
		startPositions = { [0] = { 1, 1 }, { 2, 2 }, { 3, 3 }, { 4, 4 } }
		deadTeams = { [1] = true, [2] = true }
		widget:TeamDied(1)
		widget:TeamDied(2)
		draw()
		assert.is_true(math.abs(all / 2 - clickableHeight(20)) <= 1)
		for _, target in ipairs(clickBadges()) do
			assert.is_true(target[1] == 1 or target[1] == 4)
		end
	end)

	it("takes no clicks while hidden or with too many allyteams to draw", function()
		load(4)
		draw()
		hidden = true
		assert.are.equal(0, clickableHeight(20))
		hidden = false
		assert.is_true(clickableHeight(20) > 0)
		load(17)
		draw()
		assert.are.equal(0, clickableHeight(20))
	end)
end)
