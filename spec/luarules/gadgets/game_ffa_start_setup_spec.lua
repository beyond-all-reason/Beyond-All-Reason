local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local ROUNDS = 1000

local function loadGadget(allyTeamList, startBoxes)
	local env = SpecEnv.new({
		gadget = {},
		gadgetHandler = {
			IsSyncedCode = function()
				return true
			end,
			RemoveGadget = function() end,
		},
		BAR = {
			Utilities = {
				Gametype = {
					IsFFA = function()
						return true
					end,
				},
				GetAllyTeamList = function()
					return allyTeamList
				end,
			},
		},
		Game = { mapName = "Test Map" },
		VFS = {
			DirList = function()
				return {}
			end,
			FileExists = function()
				return false
			end,
		},
		Spring = {
			SetLogSectionFilterLevel = function() end,
			GetModOptions = function()
				return { teamffa_start_boxes_shuffle = true }
			end,
			GetAllyTeamStartBox = function(allyTeamID)
				return unpack(startBoxes[allyTeamID])
			end,
			SetAllyTeamStartBox = function(allyTeamID, xmin, zmin, xmax, zmax)
				startBoxes[allyTeamID] = { xmin, zmin, xmax, zmax }
			end,
		},
		includes = {
			["luarules/gadgets/include/startbox_utilities.lua"] = {
				GetConfig = function()
					return {}, false, false
				end,
			},
		},
	})
	SpecEnv.include(env, "luarules/gadgets/game_ffa_start_setup.lua")

	return env.gadget
end

local function boxOf(allyTeamID)
	return { allyTeamID * 100, 10, allyTeamID * 100 + 50, 60 }
end

local function countAssignments(allyTeamList)
	local startBoxes = {}
	local ffaStartSetup = loadGadget(allyTeamList, startBoxes)

	local seen, assignments = {}, 0
	for _ = 1, ROUNDS do
		for _, allyTeamID in ipairs(allyTeamList) do
			startBoxes[allyTeamID] = boxOf(allyTeamID)
		end

		ffaStartSetup:Initialize()

		local used, assignment = {}, ""
		for _, allyTeamID in ipairs(allyTeamList) do
			local boxOwner = startBoxes[allyTeamID][1] / 100
			assert.are.same(boxOf(boxOwner), startBoxes[allyTeamID])
			assert.is_nil(used[boxOwner])
			used[boxOwner] = true
			assignment = assignment .. boxOwner
		end
		if not seen[assignment] then
			seen[assignment] = true
			assignments = assignments + 1
		end
	end

	return assignments
end

describe("game_ffa_start_setup", function()
	it("reaches every assignment of start boxes", function()
		assert.are.equal(6, countAssignments({ 0, 1, 2 }))
	end)

	it("reaches every assignment when ally team 0 is left out", function()
		assert.are.equal(6, countAssignments({ 1, 2, 3 }))
	end)

	it("reaches every assignment when the ally team IDs have a gap", function()
		assert.are.equal(24, countAssignments({ 0, 1, 2, 4 }))
	end)
end)
