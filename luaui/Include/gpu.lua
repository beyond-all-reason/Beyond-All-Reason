local renderer = string.lower(Platform.glRenderer or "")
local vendor = Platform.gpuVendor
---@cast vendor +"AMD" -- FIXME

local isNvidia = vendor == "Nvidia"
local isIntel = vendor == "Intel"
local isAMD = vendor == "AMD"
-- Apple Silicon runs through zink, which reports under Mesa: "zink Vulkan 1.3(Apple M3 Max (MESA_KOSMICKRISP))".
local isAppleSilicon = string.find(renderer, "apple m", 1, true) ~= nil

local isIntegrated = false
if isIntel then
	-- Intel's only discrete GPUs are its Arc series: "Intel(R) Arc(TM) A770", "Intel(R) Arc(TM) B580".
	isIntegrated = not string.find(renderer, "arc", 1, true)
elseif isAMD then
	-- AMD's discrete GPUs match "RX" (2016 on) or "R9" (older); integrated: "AMD Radeon(TM) Graphics", "AMD Radeon 780M".
	isIntegrated = not (string.find(renderer, "rx", 1, true) or string.find(renderer, "r9 ", 1, true))
end

return {
	renderer = renderer,
	isNvidia = isNvidia,
	isIntel = isIntel,
	isAMD = isAMD,
	isAppleSilicon = isAppleSilicon,
	isIntegrated = isIntegrated,
}
