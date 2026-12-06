---@param lavaRenderLevel number?
---@return number
return function(lavaRenderLevel)
	if lavaRenderLevel then
		return lavaRenderLevel
	end
	local level = Spring.GetGameRulesParam("lavaLevel")
	---@cast level number?
	if level and level ~= -99999 then
		return level
	end
	return 0
end
