-- How capable this machine is, which decides what the settings offer and what a first launch sets.
local isPotatoGpu = false
local gpuMem = (Platform.gpuMemorySize or 0) / 1000 -- gpuMemorySize is in KB (only Nvidia reports nonzero), /1000 ≈ MB
local gpu = VFS.Include("luaui/Include/gpu.lua")

if not Platform.glHaveGL4 then
	-- No GL4 support means the engine can't use modern rendering paths
	isPotatoGpu = true
elseif gpu.isNvidia then
	-- Nvidia reliably reports gpuMemorySize; < ~2.5 GB VRAM = low-end
	if gpuMem > 0 and gpuMem < 2500 then
		isPotatoGpu = true
	end
elseif gpu.isIntel then
	isPotatoGpu = gpu.isIntegrated
elseif gpu.isAMD then
	if gpu.isIntegrated then
		isPotatoGpu = true
		gpuMem = 0 -- AMD integrated can report incorrect gpuMemorySize, so set to 0 to avoid false positives for low VRAM
	end
elseif not gpu.isAppleSilicon then
	-- Unknown/Mesa vendor without specific detection — assume low-end
	isPotatoGpu = true
end

local hardware = { isPotatoCpu = false, isPotatoGpu = isPotatoGpu, gpuMem = gpuMem, gpu = gpu }

-- the start of infolog.txt, which this reads, does not change while the game runs
local infologRead = false
function hardware.readInfolog()
	if infologRead then
		return
	end
	infologRead = true
	local infolog = VFS.LoadFile("infolog.txt")
	if infolog then
		local fileLines = string.lines(infolog)
		for i, line in ipairs(fileLines) do
			-- scan for shader version error
			if string.find(line, "error: GLSL 1.50 is not supported", nil, true) then
				Spring.SetConfigInt("LuaShaders", 0)
			end

			-- look for system hardware
			if string.find(line, "Physical CPU Cores", nil, true) then
				if tonumber(string.match(line, "([0-9].*)")) and tonumber(string.match(line, "([0-9].*)")) <= 2 then
					hardware.isPotatoCpu = true
				end
			end

			if string.find(line, "Logical CPU Cores", nil, true) then
				if tonumber(string.match(line, "([0-9].*)")) and tonumber(string.match(line, "([0-9].*)")) <= 2 then
					hardware.isPotatoCpu = true
				end
			end

			if string.find(line:lower(), "hardware config: ", nil, true) then
				local s_ram = string.match(line, "([0-9]*MB RAM)")
				if s_ram ~= nil then
					s_ram = string.gsub(s_ram, " RAM", "")
					if tonumber(s_ram) and tonumber(s_ram) > 0 and tonumber(s_ram) < 6500 then
						hardware.isPotatoCpu = true
					end
				end
			end

			if string.find(line, "Loading widget:", nil, true) then
				break
			end
		end
	end
end

return hardware
