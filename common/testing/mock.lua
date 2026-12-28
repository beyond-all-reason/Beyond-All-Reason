local function spy(parent, target)
	local original = parent[target]
	local calls = {}
	local wrapper = function(...)
		calls[#calls + 1] = table.copy({ ... })
		return original(...)
	end
	parent[target] = wrapper
	return {
		original = original,
		calls = calls,
		remove = function()
			parent[target] = original
		end,
	}
end

local function mock(parent, target, fn)
	local original = parent[target]
	local calls = {}
	local wrapper = function(...)
		calls[#calls + 1] = table.copy({ ... })
		if fn ~= nil then
			return fn(...)
		end
	end
	parent[target] = wrapper
	return {
		original = original,
		calls = calls,
		remove = function()
			parent[target] = original
		end,
	}
end

return {
	spy = spy,
	mock = mock,
}
