local function skip()
	return Spring.GetGameFrame() <= 0
end

local function test()
	local isOk = yieldable_pcall(function()
		SyncedRun(function()
			error("expected")
		end)
	end)
	assertEqual(isOk, false)

	Test.waitFrames(2)

	local result = SyncedRun(function()
		return 1
	end)
	assertEqual(result, 1)
end

return { skip = skip, test = test }
