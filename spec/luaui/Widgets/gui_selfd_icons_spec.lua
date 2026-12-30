local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local CMD = {
	INSERT = 1,
	REMOVE = 2,
	WAIT = 5,
	MOVE = 10,
	FIRE_STATE = 45,
	SELFD = 65,
	STOCKPILE = 100,
	REPEAT = 115,
	TRAJECTORY = 120,
	IDLEMODE = 145,
}
local GameCMD = { WANT_CLOAK = 37382 }

describe("Self-destruct icons", function()
	local widget, iconsDrawn

	local function returns(value)
		return function()
			return value
		end
	end
	local noop = function() end

	before_each(function()
		widget = {}
		local env = SpecEnv.new({
			widget = widget,
			widgetHandler = { UpdateCallIn = noop, RemoveCallIn = noop },
			WG = { fonts = { getFont = noop } },
			CMD = CMD,
			GameCMD = GameCMD,
			Engine = { FeatureSupport = {} },
			UnitDefs = { [1] = { name = "armguard", xsize = 6, zsize = 6 } },
			gl = {
				CreateList = returns(1),
				DeleteList = noop,
				DepthTest = noop,
				DrawListAtUnit = function()
					iconsDrawn = iconsDrawn + 1
				end,
			},
			Spring = {
				GetAllUnits = returns({ 7 }),
				GetCameraDirection = noop,
				GetLocalPlayerID = returns(0),
				GetSpectatingState = noop,
				GetUnitCommandCount = returns(2),
				GetUnitCurrentCommand = function(_, i)
					return i == 2 and CMD.SELFD or CMD.MOVE
				end,
				GetUnitDefID = returns(1),
				GetUnitSelfDTime = returns(0),
				GetUnitTransporter = noop,
				IsGUIHidden = noop,
				IsUnitAllied = returns(true),
				IsUnitIcon = returns(false),
				IsUnitInView = returns(true),
			},
		})
		SpecEnv.include(env, "luaui/Widgets/gui_selfd_icons.lua")
		widget:Initialize()
	end)

	local function iconsAfter(cmdID, shift)
		widget:UnitCommand(7, 1, 0, cmdID, {}, { shift = shift })
		iconsDrawn = 0
		widget:DrawWorld()
		return iconsDrawn
	end

	it("keeps the icon of a queued self-destruct for commands that leave the queue alone", function()
		for _, name in ipairs({
			"INSERT",
			"REMOVE",
			"WAIT",
			"STOCKPILE",
			"FIRE_STATE",
			"REPEAT",
			"TRAJECTORY",
			"IDLEMODE",
		}) do
			assert.are.equal(1, iconsAfter(CMD[name], false), name)
		end
		assert.are.equal(1, iconsAfter(GameCMD.WANT_CLOAK, false))
		assert.are.equal(1, iconsAfter(CMD.MOVE, true))
	end)

	it("drops the icon when an order replaces the queue", function()
		assert.are.equal(0, iconsAfter(CMD.MOVE, false))
	end)
end)
