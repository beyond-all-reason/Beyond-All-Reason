local SpecEnv = require("spec/support/spec_env")

local function noop() end

local function loadPassenger(projectiles, rays)
	local passenger = { id = 7, slotID = 1, height = 32, radius = 16 }
	local env = SpecEnv.new({
		transporterID = 1,
		cargo = { passengers = { [7] = passenger } },
		UnitDefs = { [2] = { customParams = { paratrooper = true } } },
		Move = noop,
		Turn = noop,
		SetSignalMask = noop,
		CargoHandler = {
			BeginLoading = noop,
			EndLoading = noop,
			Register = noop,
			BeginUnloading = noop,
			EndUnloading = noop,
			Unregister = noop,
		},
		TransportAPI = { EnablePassenger = noop, DisablePassenger = noop },
		Spring = {
			MoveCtrl = { Disable = noop },
			UnitScript = { GetScriptEnv = noop },
			GetCOBScriptID = noop,
			GetUnitDefID = function()
				return 2
			end,
			ValidUnitID = function()
				return true
			end,
			GetUnitIsDead = function()
				return false
			end,
			GetUnitPosition = noop,
			GetUnitRotation = noop,
			SetUnitRulesParam = noop,
			SetUnitRadiusAndHeight = noop,
			SetUnitPhysicalStateBit = noop,
			UnitAttach = noop,
			UnitDetach = noop,
			GetUnitBlocking = function()
				return true, true, projectiles, rays
			end,
			SetUnitBlocking = function(_, _, _, p, r)
				projectiles, rays = p, r
			end,
		},
	})
	SpecEnv.include(env, "scripts/Units/airTransports/TransportAnimator.lua")
	SpecEnv.include(env, "scripts/Units/airTransports/GenericAnimator.lua")
	env.TransportAnimator.Load(passenger, false)
	assert.same({ false, false }, { projectiles, rays })
	return env, passenger
end

describe("Tractor beam passenger collisions", function()
	it("restores direct hits when a Commando survives the transport's destruction", function()
		local env = loadPassenger(true, true)
		env.GenericAnimator.Killed(100)
		local _, _, projectiles, rays = env.Spring.GetUnitBlocking(7)
		assert.same({ true, true }, { projectiles, rays })
	end)

	it("preserves disabled projectile collisions on normal unload", function()
		local env, passenger = loadPassenger(false, true)
		env.TransportAnimator.Unload(passenger, 0, 0, 0, false)
		local _, _, projectiles, rays = env.Spring.GetUnitBlocking(7)
		assert.same({ false, true }, { projectiles, rays })
	end)
end)
