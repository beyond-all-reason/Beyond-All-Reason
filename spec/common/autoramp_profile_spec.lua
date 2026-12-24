local Autoramp = require("common/autoramp_profile")

local STEP_X = 2000

local function compute(step, overrides)
	local opts = {
		cellSize = 8,
		mapSizeX = 4096,
		mapSizeZ = 4096,
		getHeight = function(x)
			return x < STEP_X and 100 or 100 + step
		end,
		centerX = STEP_X,
		centerZ = 2048,
		radius = 400,
		angleDeg = 20,
		falloffK = 0,
		edgeNoiseK = 0,
		erosionK = 0,
		talusK = 0,
		seed = 1,
		startMode = "average",
	}
	for key, value in pairs(overrides or {}) do
		opts[key] = value
	end
	return Autoramp.compute(opts)
end

describe("autoramp_profile", function()
	it("never steps down across the face of a low cliff", function()
		for _, case in ipairs({ { 12.5, 12 }, { 12.5, 20 }, { 12.5, 30 }, { 20, 20 } }) do
			for _, cellSize in ipairs({ 8, 32 }) do
				local result = compute(case[1], { angleDeg = case[2], cellSize = cellSize })
				local rowBase = (result.n - 1) / 2 * result.n
				for i = 2, result.n do
					local before, after = result.newH[rowBase + i - 1], result.newH[rowBase + i]
					assert.is_true(
						after >= before - 1e-3,
						("step %g cell %d: %g -> %g"):format(case[1], cellSize, before, after)
					)
				end
			end
		end
	end)

	it("finds nothing to restyle on flat ground or a step below the minimum height", function()
		assert.are.same({ nil, "no_cliff" }, { compute(0) })
		assert.are.same({ nil, "no_span" }, { compute(10) })
	end)

	it("gives the same heights for the same input", function()
		local overrides = { falloffK = 0.5, edgeNoiseK = 0.5, erosionK = 0.5, talusK = 0.5, seed = 9 }
		local first = compute(100, overrides).newH
		compute(100, { edgeNoiseK = 0.5, seed = 3 })
		assert.are.same(first, compute(100, overrides).newH)
	end)
end)
