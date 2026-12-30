local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local ERASE_FRAMES = 60 * 30
local LOAD_FRAME = 20000

describe("Auto mapmark eraser", function()
	---@type table<string, any>
	local eraser
	---@type table[]
	local erased
	---@type any, any, any
	local spectating, isSpec, sender

	before_each(function()
		eraser, erased, spectating, isSpec = {}, {}, false, {}
		local env = SpecEnv.new({
			widget = eraser,
			WG = {},
			Spring = {
				GetGameFrame = function()
					return LOAD_FRAME
				end,
				GetLocalPlayerID = function()
					return 0
				end,
				GetPlayerInfo = function(playerID)
					return "player" .. playerID, true, isSpec[playerID] == true
				end,
				GetSpectatingState = function()
					return spectating
				end,
				MarkerErasePosition = function(x, y, z, _, _, playerID)
					erased[#erased + 1] = { x, z }
					sender = playerID
					eraser:MapDrawCmd(playerID, "erase", x, y, z, 100)
				end,
			},
		})
		SpecEnv.include(env, "luaui/Widgets/map_auto_mapmark_eraser.lua")
		eraser:Initialize()
	end)

	local frame
	local function runTo(lastFrame)
		for f = frame or 0, lastFrame do
			eraser:GameFrame(f)
		end
		frame = lastFrame + 1
	end

	before_each(function()
		frame = nil
	end)

	it("waits for a newer mark nearby and erases both once", function()
		runTo(0)
		eraser:MapDrawCmd(1, "point", 500, 0, 500, "")
		runTo(1000)
		eraser:MapDrawCmd(2, "point", 550, 0, 500, "")
		runTo(1000 + ERASE_FRAMES - 1)
		assert.same({}, erased)
		runTo(1000 + 3 * ERASE_FRAMES)
		assert.equal(1, #erased)
	end)

	it("only waits for the marks the erase would take", function()
		isSpec[2] = true
		runTo(0)
		eraser:MapDrawCmd(1, "point", 500, 0, 500, "")
		runTo(1000)
		eraser:MapDrawCmd(2, "point", 500, 0, 500, "")
		runTo(ERASE_FRAMES)
		assert.equal(1, #erased)
		runTo(1000 + ERASE_FRAMES)
		assert.equal(2, #erased)
	end)

	it("waits for marks of either side while spectating", function()
		spectating = true
		isSpec[2] = true
		runTo(0)
		eraser:MapDrawCmd(1, "point", 500, 0, 500, "")
		runTo(1000)
		eraser:MapDrawCmd(2, "point", 500, 0, 500, "")
		runTo(ERASE_FRAMES)
		assert.equal(0, #erased)
	end)

	it("stops waiting on a spot that is pinged again and again", function()
		runTo(0)
		for i = 0, 5 do
			eraser:MapDrawCmd(1, "point", 500, 0, 500, "")
			runTo((i + 1) * 1000)
		end
		assert.equal(1, #erased)
	end)

	it("forgets marks a player erased by hand", function()
		runTo(0)
		eraser:MapDrawCmd(1, "point", 500, 0, 500, "")
		eraser:MapDrawCmd(2, "erase", 520, 0, 500, 100)
		runTo(ERASE_FRAMES)
		assert.same({}, erased)
	end)

	it("erases the marks of an ally who died since as the local player", function()
		runTo(0)
		eraser:MapDrawCmd(1, "point", 500, 0, 500, "")
		isSpec[1] = true
		runTo(ERASE_FRAMES)
		assert.same({ { 500, 500 } }, erased)
		assert.equal(0, sender)
	end)

	it("erases a mark placed while paused, before the first frame it sees", function()
		eraser:MapDrawCmd(1, "point", 500, 0, 500, "")
		frame = LOAD_FRAME + 1
		runTo(LOAD_FRAME + ERASE_FRAMES)
		assert.equal(1, #erased)
	end)
end)
