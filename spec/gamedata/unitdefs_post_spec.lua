local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local tableFunctions = VFS.Include("common/springUtilities/tableFunctions.lua")

local noop = function() end

describe("unitdefs_post tweak options", function()
	local echoes

	local function postProcess(modOptions)
		echoes = {}
		modOptions.zombies = "disabled"
		local env = SpecEnv.new({
			UnitDefs = { armcom = { health = 100 } },
			BAR = {
				GetModOptionsCopy = function()
					return modOptions
				end,
				Utilities = { CustomKeyToUsefulTable = tableFunctions.CustomKeyToUsefulTable },
			},
			Spring = {
				GetModOptions = function()
					return modOptions
				end,
				Echo = function(text)
					echoes[#echoes + 1] = text
				end,
			},
			includes = {
				["gamedata/system.lua"] = {
					lowerkeys = function(t)
						return t
					end,
				},
				["gamedata/alldefs_post.lua"] = { UnitDef_Post = noop, PrebakeUnitDefs = noop },
				["gamedata/post_save_to_customparams.lua"] = {},
				["gamedata/scavengers/unitdef_post.lua"] = {},
			},
		})
		SpecEnv.include(env, "gamedata/unitdefs_post.lua")
		return env.UnitDefs.armcom
	end

	it("skips empty slots", function()
		postProcess({ tweakdefs = "", tweakdefs1 = "", tweakunits = "" })
		assert.are.same({}, echoes)
	end)

	it("records a tweakunits that fails and applies the one beside it", function()
		for _, broken in ipairs({ "{armcom={health=}}", "{armcom={health=nil+1}}" }) do
			local armcom = postProcess({
				tweakunits = string.base64Encode(broken),
				tweakunits1 = string.base64Encode("{armcom={health=200}}"),
			})
			assert.is_truthy(armcom.customparams.tweak_errors:find("^tweakunits\t%[string .+%]:1: "))
			assert.are.equal(200, armcom.health)
		end
	end)

	it("records nothing for a valid tweakunits", function()
		assert.is_nil(postProcess({ tweakunits = string.base64Encode("{}") }).customparams.tweak_errors)
	end)
end)
