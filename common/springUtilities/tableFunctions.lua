local function customKeyToUsefulTable(dataRaw)
	if not dataRaw then
		return
	end
	dataRaw = string.gsub(dataRaw, "_+$", "") -- a trailing '_' stands for '=' padding, which the decoder does not need
	dataRaw = string.base64Decode(dataRaw)
	local dataFunc, err = loadstring("return " .. dataRaw)
	if dataFunc then
		-- Sandboxed func env:
		setfenv(dataFunc, {})
		local success, result = pcall(dataFunc)
		if success then
			return result
		end
		err = result
	end
	Spring.Echo("Customkey error", err)
	return nil, err
end

return {
	CustomKeyToUsefulTable = customKeyToUsefulTable,
}
