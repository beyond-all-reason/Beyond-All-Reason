local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Get Player Data",
		desc = "",
		author = "Floris",
		date = "July 2018",
		license = "GNU GPL, v2 or later",
		layer = -999999,
		enabled = true,
	}
end

--------------------------------------------------------------------------------
-- Configuration
--------------------------------------------------------------------------------

local screenshotWidthLq = 360
local screenshotWidth = 600
local screenshotWidthHq = 900
local screenshotRequestTimeoutMs = 60000

--------------------------------------------------------------------------------

local isSingleplayer = BAR.Utilities.Gametype.IsSinglePlayer()

if gadgetHandler:IsSyncedCode() then
	local authToken = string.randomString(2)
	_G.authTokenPlayerData = authToken

	-- Cache token bytes to avoid string allocations in the hot path
	local tokenByte1, tokenByte2 = string.byte(authToken, 1, 2)
	-- 's' = 115, 'd' = 100, 's' = 115
	local sb1, sb2_d, sb2_s = 115, 100, 115

	local screenshotTargets = {} -- [requestingPlayerID] = targetPlayerID of the latest request

	function gadget:RecvLuaMsg(msg, player)
		-- Fast allocation-free checks: length guard + byte comparisons before any sub()
		if #msg < 5 then
			return
		end
		local b3, b4 = string.byte(msg, 3, 4)
		if b3 ~= tokenByte1 or b4 ~= tokenByte2 then
			return
		end
		local b1, b2 = string.byte(msg, 1, 2)
		if b1 ~= sb1 then
			return
		end
		if b2 == sb2_d then -- "sd"
			local name = Spring.GetPlayerInfo(player, false)
			local semicolonPos = string.find(msg, ";", 5)
			if not semicolonPos then
				return
			end
			local requestingPlayerID = string.sub(msg, 5, semicolonPos - 1)
			if screenshotTargets[tonumber(requestingPlayerID)] ~= player then
				return
			end
			local data = string.sub(msg, semicolonPos + 1)
			SendToUnsynced("ReceiveScreenshot", requestingPlayerID .. ";" .. name .. ";" .. data)
			return true
		elseif b2 == sb2_s then -- "ss"
			if not _G.permissions.playerdata[BAR.Utilities.GetAccountID(player)] then
				return
			end
			-- Format: "ss" + authToken + width + ";" + targetPlayerID, then append requestingPlayerID
			local targetPlayerID = string.match(msg, "^%d+;(%d+)$", 5)
			if not targetPlayerID then
				return
			end
			screenshotTargets[player] = tonumber(targetPlayerID)
			local screenshotData = string.sub(msg, 5) .. ";" .. player
			SendToUnsynced("StartScreenshot", screenshotData)
			return true
		end
	end
else
	local authToken = SYNCED.authTokenPlayerData

	-- Screenshot capture variables
	local queueScreenshot, queueScreenShotHeight, queueScreenShotHeightBatch, queueScreenShotH, queueScreenShotHmax
	local queueScreenShotWidth, queueScreenshotGameframe, queueScreenShotPixels, queueScreenShotBroadcastChars, queueScreenShotCharsPerBroadcast, pixels
	local queueScreenShotTexture -- Texture to store the captured and downscaled framebuffer
	local queueScreenShotRequestingPlayerID -- ID of the player who requested this screenshot

	-- Screenshot display variables
	local screenshotVars = {} -- containing: finished, width, height, gameframe, data, dataLast, dlist, texture, player, filename, saved, saveQueued, posX, posY, quality
	local totalTime = 0
	local screenshotCompressedBytes = 0
	local screenshotRequestInProgress = false
	local screenshotRequestStartedAt = 0

	-- Font
	local fontfile = "fonts/" .. Spring.GetConfigString("bar_font2", "Exo2-SemiBold.otf")
	local vsx, vsy = Spring.GetViewGeometry()
	local uiScale = math.max(vsy / 1080, 1)
	local fontfileSize = 26
	local fontfileOutlineSize = 9
	local fontfileOutlineStrength = 1.7

	local myPlayerID = Spring.GetLocalPlayerID()
	local myPlayerName = Spring.GetPlayerInfo(myPlayerID)
	local function isAuthorized()
		local acID = BAR.Utilities.GetAccountID(myPlayerID)
		local perms = SYNCED.permissions.playerdata
		return perms and (perms[acID] or (myPlayerName and perms[myPlayerName]))
	end

	function gadget:Initialize()
		gadgetHandler:AddSyncAction("ReceiveScreenshot", ReceiveScreenshot)
		gadgetHandler:AddSyncAction("StartScreenshot", StartScreenshot)
		if isAuthorized() then
			gadgetHandler:AddChatAction("getscreenshot", GetScreenshot, "")
			gadgetHandler:AddChatAction("getscreenshotlq", GetScreenshotLq, "")
			gadgetHandler:AddChatAction("getscreenshothq", GetScreenshotHq, "")
		end
		gadget:ViewResize()
	end

	function gadget:Shutdown()
		if screenshotVars.dlist then
			gl.DeleteList(screenshotVars.dlist)
		end
		if font then
			gl.DeleteFont(font)
		end
		gadgetHandler:RemoveChatAction("getscreenshot")
		gadgetHandler:RemoveChatAction("getscreenshotlq")
		gadgetHandler:RemoveChatAction("getscreenshothq")
	end

	function gadget:ViewResize()
		vsx, vsy = Spring.GetViewGeometry()
		uiScale = math.max(vsy / 1080, 1)

		-- Reload font
		if font then
			gl.DeleteFont(font)
		end
		font = gl.LoadFont(fontfile, fontfileSize * uiScale, fontfileOutlineSize * uiScale, fontfileOutlineStrength)
	end

	function gadget:Update(dt)
		totalTime = totalTime + (dt * 1000)
		if screenshotRequestInProgress and (totalTime - screenshotRequestStartedAt > screenshotRequestTimeoutMs) then
			screenshotRequestInProgress = false
			Spring.Echo("Screenshot request timed out after 60 seconds. You can try again.")
		end
	end

	local function getPlayerIdFromName(targetPlayerName)
		for _, pID in ipairs(Spring.GetPlayerList()) do
			local name = Spring.GetPlayerInfo(pID, false)
			if name == targetPlayerName then
				return pID
			end
		end
		return nil
	end

	local function requestScreenshot(targetPlayerName, width, callerID)
		if not isAuthorized() then
			return
		end
		-- Only the client whose playerID matches the caller should send the request.
		-- AddChatAction fires on every client, so without this guard every authorized
		-- client would send a duplicate screenshot request.
		if callerID ~= myPlayerID then
			return
		end
		if screenshotRequestInProgress then
			if totalTime - screenshotRequestStartedAt <= screenshotRequestTimeoutMs then
				Spring.Echo("Screenshot request already in progress. Ignoring new request.")
				return
			end
			screenshotRequestInProgress = false
		end
		if not targetPlayerName then
			return
		end
		local targetPlayerID = getPlayerIdFromName(targetPlayerName)
		if not targetPlayerID then
			Spring.Echo("Player not found: " .. targetPlayerName)
			return
		end
		-- Send message to synced code, which will forward to unsynced
		-- Format: width;targetPlayerID (requestingPlayerID comes from RecvLuaMsg player param)
		Spring.SendLuaRulesMsg("ss" .. authToken .. width .. ";" .. targetPlayerID)
		screenshotRequestInProgress = true
		screenshotRequestStartedAt = totalTime
	end

	function GetScreenshot(_, line, words, player)
		requestScreenshot(words[1], screenshotWidth, player)
	end

	function GetScreenshotLq(_, line, words, player)
		requestScreenshot(words[1], screenshotWidthLq, player)
	end

	function GetScreenshotHq(_, line, words, player)
		requestScreenshot(words[1], screenshotWidthHq, player)
	end

	-- Optimized encoding using base64 charset (6 bits per char)
	local ENCODE_CHARS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz+/"

	function DEC_CHAR(IN)
		-- Convert 0-63 range to single base64 character
		local idx = math.floor(IN) + 1
		if idx < 1 then
			idx = 1
		end
		if idx > 64 then
			idx = 64
		end
		return string.sub(ENCODE_CHARS, idx, idx)
	end

	function IsOnRect(x, y, BLcornerX, BLcornerY, TRcornerX, TRcornerY)
		return x >= BLcornerX and x <= TRcornerX and y >= BLcornerY and y <= TRcornerY
	end

	local sec = 0
	local screenshotInitialized = false
	local screenshotCaptured = false

	function StartScreenshot(_, msg)
		local parts = {}
		for part in string.gmatch(msg, "[^;]+") do
			parts[#parts + 1] = part
		end
		local width = tonumber(parts[1])
		local targetPlayerID = tonumber(parts[2])
		local requestingPlayerID = tonumber(parts[3]) -- Appended by synced RecvLuaMsg from player param

		-- Only capture if this client's player ID matches the target
		if not targetPlayerID or targetPlayerID ~= myPlayerID then
			return
		end

		-- Check if requesting player is authorized
		if not requestingPlayerID then
			return
		end

		local _, _, requestingSpec = Spring.GetPlayerInfo(requestingPlayerID, false)
		local _, _, mySpec = Spring.GetPlayerInfo(myPlayerID, false)

		-- Allow screenshot if: singleplayer OR (requesting player is a spec) OR (I'm a spec)
		if not isSingleplayer and not requestingSpec and not mySpec then
			return -- Silently reject if conditions not met
		end

		-- Clamp screenshot width to screen width
		local vsx, vsy = Spring.GetViewGeometry()
		queueScreenShotWidth = math.min(width, vsx)
		queueScreenShotHeightBatch = math.max(1, math.floor(1500 / queueScreenShotWidth))

		queueScreenshot = true
		queueScreenshotGameframe = Spring.GetGameFrame()
		queueScreenShotHeight = math.min(math.floor(queueScreenShotWidth * (vsy / vsx)), vsy)
		queueScreenShotH = 0
		queueScreenShotHmax = queueScreenShotH + queueScreenShotHeightBatch
		queueScreenShotPixels = {}
		queueScreenShotBroadcastChars = 0
		queueScreenShotCharsPerBroadcast = 7000
		queueScreenShotRequestingPlayerID = requestingPlayerID
		screenshotInitialized = false
		screenshotCaptured = false
		sec = 0
		--Spring.Echo("Starting screenshot capture: " .. queueScreenShotWidth .. "x" .. queueScreenShotHeight)
	end

	function gadget:DrawScreenPost()
		if not queueScreenshot then
			return
		end
		-- First frame: just prepare textures, don't capture yet
		if not screenshotInitialized then
			-- Create a downscaled texture with FBO support for later reading
			queueScreenShotTexture = gl.CreateTexture(queueScreenShotWidth, queueScreenShotHeight, {
				border = false,
				min_filter = GL.LINEAR,
				mag_filter = GL.LINEAR,
				wrap_s = GL.CLAMP,
				wrap_t = GL.CLAMP,
				fbo = true,
			})

			if not queueScreenShotTexture then
				--Spring.Echo("Failed to create texture for screenshot")
				queueScreenshot = false
				return
			end

			screenshotInitialized = true
			return
		end

		-- Second frame: now capture the framebuffer (which includes widgets from previous frame)
		if not screenshotCaptured then
			local vsx, vsy = Spring.GetViewGeometry()

			-- Create a full-size texture to capture the current framebuffer
			local fullSizeTexture = gl.CreateTexture(vsx, vsy, {
				border = false,
				min_filter = GL.LINEAR,
				mag_filter = GL.LINEAR,
				wrap_s = GL.CLAMP,
				wrap_t = GL.CLAMP,
			})

			-- Capture the framebuffer immediately (GPU operation, instant)
			-- This captures the PREVIOUS frame's complete render including widgets
			gl.CopyToTexture(fullSizeTexture, 0, 0, 0, 0, vsx, vsy)

			-- Calculate intermediate sizes (downscale by ~2x each pass)
			local passes = {}
			local currentW, currentH = vsx, vsy
			local targetW, targetH = queueScreenShotWidth, queueScreenShotHeight

			-- Build downscaling chain
			while currentW / targetW > 2 or currentH / targetH > 2 do
				currentW = math.max(targetW, math.floor(currentW / 2))
				currentH = math.max(targetH, math.floor(currentH / 2))
				table.insert(passes, { currentW, currentH })
			end

			-- Apply multi-pass downscaling
			if #passes > 0 then
				local sourceTexture = fullSizeTexture
				for i = 1, #passes do
					local w, h = passes[i][1], passes[i][2]
					local intermediateTexture = gl.CreateTexture(w, h, {
						border = false,
						min_filter = GL.LINEAR,
						mag_filter = GL.LINEAR,
						wrap_s = GL.CLAMP,
						wrap_t = GL.CLAMP,
						fbo = true,
					})

					gl.RenderToTexture(intermediateTexture, function()
						gl.BlendFunc(GL.ONE, GL.ZERO) -- Disable blending for accurate color copy
						gl.Color(1, 1, 1, 1)
						gl.Texture(sourceTexture)
						-- Use simple TexRect for intermediate passes
						gl.TexRect(-1, -1, 1, 1)
						gl.Texture(false)
						gl.BlendFunc(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA) -- Restore default blending
					end) -- Clean up previous intermediate texture (but not the original)
					if sourceTexture ~= fullSizeTexture then
						gl.DeleteTexture(sourceTexture)
					end
					sourceTexture = intermediateTexture
				end

				-- Final pass - flip only if even number of passes (odd already flipped, even needs flip)
				local needsFlip = (#passes % 2 == 0)
				gl.RenderToTexture(queueScreenShotTexture, function()
					gl.BlendFunc(GL.ONE, GL.ZERO)
					gl.Color(1, 1, 1, 1)
					gl.Texture(sourceTexture)
					if needsFlip then
						gl.TexRect(-1, 1, 1, -1) -- Flip for even passes
					else
						gl.TexRect(-1, -1, 1, 1) -- Normal for odd passes
					end
					gl.Texture(false)
					gl.BlendFunc(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
				end)
				-- Clean up
				if sourceTexture ~= fullSizeTexture then
					gl.DeleteTexture(sourceTexture)
				end
			else
				-- No intermediate passes needed, direct downscale with flip (0 passes = even)
				gl.RenderToTexture(queueScreenShotTexture, function()
					gl.BlendFunc(GL.ONE, GL.ZERO)
					gl.Color(1, 1, 1, 1)
					gl.Texture(fullSizeTexture)
					gl.TexRect(-1, 1, 1, -1) -- Flip Y
					gl.Texture(false)
					gl.BlendFunc(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
				end)
			end
			-- Delete the full-size texture, we don't need it anymore
			gl.DeleteTexture(fullSizeTexture)

			screenshotCaptured = true
			return
		end

		sec = sec + Spring.GetLastUpdateSeconds()
		if sec > 0.03 then
			sec = 0

			-- Read pixels from the downscaled texture in row chunks
			gl.RenderToTexture(queueScreenShotTexture, function()
				local rowsToRead = math.min(queueScreenShotHeightBatch, queueScreenShotHeight - queueScreenShotH)
				if rowsToRead > 0 then
					-- Read one row at a time for consistency
					for row = 0, rowsToRead - 1 do
						local currentRow = queueScreenShotH + row
						if currentRow < queueScreenShotHeight then
							-- Read single row with RGB format
							local pixelData = gl.ReadPixels(0, currentRow, queueScreenShotWidth, 1, GL.RGB)
							if pixelData then
								-- 4:2:0 chroma subsampling with 5-bit precision
								for pixelIdx = 1, #pixelData, 2 do
									local pixel1 = pixelData[pixelIdx]
									local r1, g1, b1 = pixel1[1] or 0, pixel1[2] or 0, pixel1[3] or 0
									local y1 = 0.299 * r1 + 0.587 * g1 + 0.114 * b1
									local y1_q = math.floor(y1 * 31 + 0.5) -- 5 bits

									if pixelIdx + 1 <= #pixelData then
										local pixel2 = pixelData[pixelIdx + 1]
										local r2, g2, b2 = pixel2[1] or 0, pixel2[2] or 0, pixel2[3] or 0
										local y2 = 0.299 * r2 + 0.587 * g2 + 0.114 * b2
										local y2_q = math.floor(y2 * 31 + 0.5) -- 5 bits

										-- Average RGB for chroma
										local r_avg = (r1 + r2) * 0.5
										local g_avg = (g1 + g2) * 0.5
										local b_avg = (b1 + b2) * 0.5
										local y_avg = 0.299 * r_avg + 0.587 * g_avg + 0.114 * b_avg
										local u = (b_avg - y_avg) * 0.492 + 0.5
										local v = (r_avg - y_avg) * 0.877 + 0.5
										local u_q = math.floor(u * 31 + 0.5) -- 5 bits
										local v_q = math.floor(v * 31 + 0.5) -- 5 bits

										-- Pack as 4 chars: Y1, Y2, U, V (each 5-bit)
										queueScreenShotBroadcastChars = queueScreenShotBroadcastChars + 4
										queueScreenShotPixels[#queueScreenShotPixels + 1] = DEC_CHAR(y1_q)
											.. DEC_CHAR(y2_q)
											.. DEC_CHAR(u_q)
											.. DEC_CHAR(v_q)
									else
										-- Odd pixel: Y, U, V in 3 chars
										local u = (b1 - y1) * 0.492 + 0.5
										local v = (r1 - y1) * 0.877 + 0.5
										local u_q = math.floor(u * 31 + 0.5)
										local v_q = math.floor(v * 31 + 0.5)

										queueScreenShotBroadcastChars = queueScreenShotBroadcastChars + 3
										queueScreenShotPixels[#queueScreenShotPixels + 1] = DEC_CHAR(y1_q)
											.. DEC_CHAR(u_q)
											.. DEC_CHAR(v_q)
									end
								end
							end
						end
					end
					queueScreenShotH = queueScreenShotH + rowsToRead
				end
			end)

			queueScreenShotHmax = queueScreenShotH + queueScreenShotHeightBatch
			if queueScreenShotHmax > queueScreenShotHeight then
				queueScreenShotHmax = queueScreenShotHeight
			end

			if
				queueScreenShotBroadcastChars >= queueScreenShotCharsPerBroadcast
				or queueScreenShotH >= queueScreenShotHeight
			then
				local finished = "0"
				if queueScreenShotH >= queueScreenShotHeight then
					finished = "1"
				end
				local data = finished
					.. ";"
					.. queueScreenShotWidth
					.. ";"
					.. queueScreenShotHeight
					.. ";"
					.. queueScreenshotGameframe
					.. ";"
					.. table.concat(queueScreenShotPixels)
				local message = "sd"
					.. authToken
					.. queueScreenShotRequestingPlayerID
					.. ";screenshot;"
					.. VFS.ZlibCompress(data)
				Spring.SendLuaRulesMsg(message)
				queueScreenShotBroadcastChars = 0
				queueScreenShotPixels = {}
				data = nil
				if finished == "1" then
					if queueScreenShotTexture then
						gl.DeleteTexture(queueScreenShotTexture)
						queueScreenShotTexture = nil
					end
					queueScreenshot = nil
					screenshotInitialized = false
					screenshotCaptured = false
				end
			end
		end
	end

	function ReceiveScreenshot(_, msg)
		-- Extract requestingPlayerID from the message
		local semicolonPos = string.find(msg, ";")
		if not semicolonPos then
			return
		end
		local requestingPlayerID = tonumber(string.sub(msg, 1, semicolonPos - 1))

		-- Only process if this client is the requester
		if requestingPlayerID ~= myPlayerID then
			return
		end

		-- Extract playerName and data (data includes "screenshot;" + compressed content)
		local remainingMsg = string.sub(msg, semicolonPos + 1)
		local secondSemicolonPos = string.find(remainingMsg, ";")
		if not secondSemicolonPos then
			return
		end
		local playerName = string.sub(remainingMsg, 1, secondSemicolonPos - 1)
		local data = string.sub(remainingMsg, secondSemicolonPos + 1)

		local _, _, mySpec = Spring.GetPlayerInfo(myPlayerID, false)
		-- data format is "screenshot;compressed_data", and PlayerDataBroadcast expects "playerName;msgType;data"
		-- So we need to prepend playerName to the data
		local fullMsg = playerName .. ";" .. data

		-- Check authorization - extract first char of compressed data to check if it's '1'
		local thirdSemicolonPos = string.find(data, ";")
		local screenshotTypeCheck = thirdSemicolonPos and string.sub(data, thirdSemicolonPos + 1, thirdSemicolonPos + 1)
			or ""

		if isAuthorized() and (mySpec or isSingleplayer or screenshotTypeCheck == "1") then
			PlayerDataBroadcast(myPlayerName, fullMsg)
		end
	end

	function toPixels(str)
		local chars = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz+/"
		local pixels = {}
		local pixelsCount = 0

		-- Build reverse lookup table for faster character decoding
		local charLookup = {}
		for ci = 1, 64 do
			charLookup[string.sub(chars, ci, ci)] = ci - 1
		end

		-- Decode 4:2:0 chroma subsampling with 5-bit precision
		local i = 1
		local strLen = string.len(str)
		while i <= strLen do
			if i + 3 <= strLen then
				-- Decode 4 chars = Y1, Y2, U, V (2 pixels)
				local c1, c2, c3, c4 = string.byte(str, i, i + 3)
				local val1 = charLookup[string.char(c1)]
				local val2 = charLookup[string.char(c2)]
				local val3 = charLookup[string.char(c3)]
				local val4 = charLookup[string.char(c4)]

				if val1 and val2 and val3 and val4 then
					-- Extract Y, U, V (5-bit each)
					local y1 = val1 / 31
					local y2 = val2 / 31
					local u = val3 / 31 - 0.5
					local v = val4 / 31 - 0.5

					-- YUV to RGB for pixel 1
					local v_r = v / 0.877
					local u_b = u / 0.492
					local u_g = 0.395 * u / 0.492
					local v_g = 0.581 * v / 0.877

					local r1 = y1 + v_r
					local g1 = y1 - u_g - v_g
					local b1 = y1 + u_b

					-- YUV to RGB for pixel 2
					local r2 = y2 + v_r
					local g2 = y2 - u_g - v_g
					local b2 = y2 + u_b

					-- Clamp values to [0,1]
					r1 = r1 < 0 and 0 or (r1 > 1 and 1 or r1)
					g1 = g1 < 0 and 0 or (g1 > 1 and 1 or g1)
					b1 = b1 < 0 and 0 or (b1 > 1 and 1 or b1)
					r2 = r2 < 0 and 0 or (r2 > 1 and 1 or r2)
					g2 = g2 < 0 and 0 or (g2 > 1 and 1 or g2)
					b2 = b2 < 0 and 0 or (b2 > 1 and 1 or b2)

					pixelsCount = pixelsCount + 1
					pixels[pixelsCount] = { r1, g1, b1 }
					pixelsCount = pixelsCount + 1
					pixels[pixelsCount] = { r2, g2, b2 }
				end
				i = i + 4
			elseif i + 2 <= strLen then
				-- Odd pixel: Y, U, V in 3 chars
				local c1, c2, c3 = string.byte(str, i, i + 2)
				local val1 = charLookup[string.char(c1)]
				local val2 = charLookup[string.char(c2)]
				local val3 = charLookup[string.char(c3)]

				if val1 and val2 and val3 then
					local y = val1 / 31
					local u = val2 / 31 - 0.5
					local v = val3 / 31 - 0.5

					local r = y + v / 0.877
					local g = y - 0.395 * u / 0.492 - 0.581 * v / 0.877
					local b = y + u / 0.492

					r = r < 0 and 0 or (r > 1 and 1 or r)
					g = g < 0 and 0 or (g > 1 and 1 or g)
					b = b < 0 and 0 or (b > 1 and 1 or b)

					pixelsCount = pixelsCount + 1
					pixels[pixelsCount] = { r, g, b }
				end
				i = i + 3
			else
				break
			end
		end
		return pixels
	end

	function PlayerDataBroadcast(playerName, msg)
		local data = ""
		local count = 0
		local startPos = 0
		local msgType

		for i = 1, string.len(msg) do
			if string.sub(msg, i, i) == ";" then
				count = count + 1
				if count == 1 then
					startPos = i + 1
					playerName = string.sub(msg, 1, i - 1)
				elseif count == 2 then
					msgType = string.sub(msg, startPos, i - 1)
					data = string.sub(msg, i + 1)
					break
				end
			end
		end

		if data then
			if msgType == "screenshot" then
				local compressedSize = string.len(data)
				screenshotCompressedBytes = screenshotCompressedBytes + compressedSize
				data = VFS.ZlibDecompress(data)
				count = 0
				for i = 1, string.len(data) do
					if string.sub(data, i, i) == ";" then
						count = count + 1
						if count == 1 then
							local finished = string.sub(data, 1, i - 1)
							screenshotVars.finished = (finished == "1")
							startPos = i + 1
						elseif count == 2 then
							screenshotVars.width = tonumber(string.sub(data, startPos, i - 1))
							startPos = i + 1
						elseif count == 3 then
							screenshotVars.height = tonumber(string.sub(data, startPos, i - 1))
							startPos = i + 1
						elseif count == 4 then
							screenshotVars.gameframe = tonumber(string.sub(data, startPos, i - 1))
							if not screenshotVars.data then
								screenshotVars.data = string.sub(data, i + 1)
							else
								screenshotVars.data = screenshotVars.data .. string.sub(data, i + 1)
							end
							break
						end
					end
				end
				data = nil
				screenshotVars.dataLast = totalTime

				if screenshotVars.finished or totalTime - 4000 > screenshotVars.dataLast then
					screenshotRequestInProgress = false
					screenshotVars.finished = true
					local compressedKB = screenshotCompressedBytes / 1024
					Spring.Echo(
						string.format(
							"Received screenshot from %s (%.0f KB, increased replay size)",
							playerName,
							compressedKB
						)
					)
					screenshotCompressedBytes = 0

					local minutes = math.floor((screenshotVars.gameframe / 30 / 60))
					local seconds = math.floor((screenshotVars.gameframe - ((minutes * 60) * 30)) / 30)
					if seconds == 0 then
						seconds = "00"
					elseif seconds < 10 then
						seconds = "0" .. seconds
					end

					screenshotVars.pixels = toPixels(screenshotVars.data)
					screenshotVars.player = playerName
					screenshotVars.filename = playerName .. "_" .. minutes .. "." .. seconds
					if Spring.GetModOptions().date_year then
						screenshotVars.filename = Spring.GetModOptions().date_year
							.. "-"
							.. Spring.GetModOptions().date_month
							.. "-"
							.. Spring.GetModOptions().date_day
							.. "_"
							.. screenshotVars.filename
					else
						screenshotVars.filename = "_" .. screenshotVars.filename
					end
					screenshotVars.filename = string.gsub(screenshotVars.filename, '[<>:"/\\|?*]', "_")

					-- Get team color for player name
					local playerList = Spring.GetPlayerList()
					local teamID, r, g, b
					for _, pID in ipairs(playerList) do
						local name = Spring.GetPlayerInfo(pID, false)
						if name == playerName then
							teamID = select(4, Spring.GetPlayerInfo(pID, false))
							if teamID then
								r, g, b = Spring.GetTeamColor(teamID)
							end
							break
						end
					end
					screenshotVars.teamColor = (r and g and b) and { r, g, b } or { 1, 1, 1 }
					screenshotVars.saveQueued = true
					screenshotVars.posX = (vsx - screenshotVars.width * uiScale) / 2
					screenshotVars.posY = (vsy - screenshotVars.height * uiScale) / 2
					-- Pixels will be converted to texture in DrawScreen()
					screenshotVars.needsTextureCreation = true
					screenshotVars.data = nil
					screenshotVars.finished = nil
				end
			end
		end
	end

	function gadget:DrawScreen()
		-- Create display list on first draw after receiving data
		if screenshotVars.needsTextureCreation and screenshotVars.pixels then
			screenshotVars.dlist = gl.CreateList(function()
				gl.Color(0, 0, 0, 0.66)
				local margin = 3
				gl.Rect(-margin, -margin, screenshotVars.width + margin, screenshotVars.height + 17 + margin)
				gl.Color(1, 1, 1, 0.025)
				gl.Rect(0, 0, screenshotVars.width, screenshotVars.height + 17)

				local row = 0
				local col = 0
				for p = 1, #screenshotVars.pixels do
					gl.Color(screenshotVars.pixels[p][1], screenshotVars.pixels[p][2], screenshotVars.pixels[p][3], 1)
					gl.Rect(col, row, col + 1, row + 1)
					col = col + 1
					if col >= screenshotVars.width then
						col = 0
						row = row + 1
					end
				end

				font:Begin()
				font:Print(
					"\255\160\160\160" .. screenshotVars.filename .. ".png",
					screenshotVars.width - 4,
					screenshotVars.height + 6.5,
					11,
					"orn"
				)
				local tc = screenshotVars.teamColor
				font:Print(
					string.char(255, math.floor(tc[1] * 255), math.floor(tc[2] * 255), math.floor(tc[3] * 255))
						.. screenshotVars.player,
					4,
					screenshotVars.height + 6.5,
					11,
					"on"
				)
				font:End()
			end)

			screenshotVars.needsTextureCreation = nil
		end

		if screenshotVars.dlist then
			if screenshotVars.saveQueued then
				-- Render at 1:1 scale for saving at a temporary location
				local tempX = 0
				local tempY = 0
				gl.PushMatrix()
				gl.Translate(tempX, tempY, 0)
				gl.CallList(screenshotVars.dlist)
				gl.PopMatrix()

				local margin = 3
				local left = 0 - margin
				local bottom = 0 - margin
				local width = screenshotVars.width + margin + margin
				local height = screenshotVars.height + margin + margin + 17
				local file = "screenshots/" .. screenshotVars.filename .. ".png"
				gl.SaveImage(left, bottom, width, height, file)
				Spring.Echo("Screenshot saved to: " .. file)
				screenshotVars.saveQueued = nil
			else
				-- Normal rendering with scaling
				gl.PushMatrix()
				gl.Translate(screenshotVars.posX, screenshotVars.posY, 0)
				gl.Scale(uiScale, uiScale, 0)
				gl.CallList(screenshotVars.dlist)
				gl.PopMatrix()
			end

			-- Handle mouse interaction (click anywhere to close)
			local mouseX, mouseY, mouseButtonL = Spring.GetMouseState()
			if screenshotVars.width and mouseButtonL then
				gl.DeleteList(screenshotVars.dlist)
				screenshotVars = {}
			end
		end
	end

	function gadget:KeyPress(key, mods, isRepeat)
		if screenshotVars.dlist and key == 27 then -- 27 is Escape key
			gl.DeleteList(screenshotVars.dlist)
			screenshotVars = {}
			return true -- Consume the key event
		end
	end
end
