-- Composable gather transform T(outX, outZ) -> srcX, srcZ over map coordinates (elmos): the chain.
--
-- A transform is built from a list of plain-data descriptors (see compose.lua), so the exact same
-- transform can be rebuilt in synced and unsynced Lua (and handed to a shader as uniforms).
--
-- Semantics are "gather": the value shown at an output position is the original value found at T(position).
-- Naming used throughout this file:
--   srcX, srcZ  a position in the ORIGINAL map that an output position reads from
--   outX, outZ  a position in the transformed (output) map
--   x, z        a position with no particular source/output meaning (e.g. between two chain steps)
-- Steps run in order; each step maps the position produced by the previous one.
--
-- Each step function returns (tapAX, tapAZ, weightA, tapBX, tapBZ): weight weightA on position A and
-- weight (1 - weightA) on position B, where B defaults to the unchanged input. That is how seams get
-- cross-faded: close to a seam a step returns two taps instead of one, and the layer blends the values
-- fetched at both.
--
-- The step kinds (reflect, rotate, nfold, tile, wallpaper, warp, zoom) live in transforms/<name>.lua and are found
-- through the registry (build, pack and describe of each). This file owns what is common to all of them: the
-- walker, the pre-image search, the select combinator (masked choice between two sub-chains, halfplane or disc mask;
-- folds inside the branches always apply), the shader program and the descriptor signature / description.

local Mathx = include("common/mathx.lua")
local Registry = include("core/registry.lua")

local floor, sin, cos, sqrt, abs, pi = math.floor, math.sin, math.cos, math.sqrt, math.abs, math.pi
local seamWeight = Mathx.seamWeight
local mirrorAxis = Mathx.mirrorAxis
local edgeFold = Mathx.edgeFold

-- upper bound on the number of candidate pre-images collected while inverting a chain
local MAX_CANDIDATES = 4096

--------------------------------------------------------------------------------
-- select masks: return weight of the "b" branch
--------------------------------------------------------------------------------

-- Builds a mask function (x, z) -> weight of branch b (0 = branch a only, 1 = branch b only).
-- mask: descriptor { kind = "disc", cx, cz, r, band } or halfplane { angle, px, pz, sign, band }
local function buildMask(mask)
	local bandWidth = mask.band or 0
	if mask.kind == "disc" then
		local centerX = mask.cx
		local centerZ = mask.cz
		local radius = mask.r
		return function(x, z)
			local deltaX = x - centerX
			local deltaZ = z - centerZ
			return seamWeight(sqrt(deltaX * deltaX + deltaZ * deltaZ) - radius, bandWidth)
		end
	end
	-- halfplane
	local tangentX = cos(mask.angle)
	local tangentZ = sin(mask.angle)
	local normalX = -tangentZ
	local normalZ = tangentX
	local lineX = mask.px
	local lineZ = mask.pz
	local sign = mask.sign or 1
	return function(x, z)
		return seamWeight(((x - lineX) * normalX + (z - lineZ) * normalZ) * sign, bandWidth)
	end
end

--------------------------------------------------------------------------------
-- chain building
--------------------------------------------------------------------------------

local buildItems

-- Builds one chain item from a descriptor. A "select" item holds a mask and two sub-chains (a and b);
-- every other kind is built by the `build` function of its transform (see the registry).
-- Each item has: f(x, z) / cand(x, z, candidates) / optional multi(x, z), desc, always, next (see link).
local function buildItem(desc, ctx)
	local item
	if desc.kind == "select" then
		-- folds inside the branches apply everywhere (see transforms/reflect.lua); the mask alone decides where a
		-- branch is used
		local inner = { W = ctx.W, H = ctx.H, always = true }
		item = {
			select = true,
			mask = buildMask(desc.mask),
			a = buildItems(desc.a or {}, inner),
			b = buildItems(desc.b or {}, inner),
		}
	else
		local transform = Registry.byName[desc.kind]
		local builder = transform and transform.build
		if not builder then
			error("map randomizer transform: unknown kind '" .. tostring(desc.kind) .. "'")
		end
		item = builder(desc, ctx)
		item.always = ctx.always
		-- the step's out-of-bounds rule per axis (desc.edgeX / desc.edgeZ = "mirror" or "repeat"); a descriptor without
		-- them (older recipes) lets positions leave the map and only the final mirror brings the tap back in
		item.edgeX, item.edgeZ = desc.edgeX, desc.edgeZ
		item.hasEdge = desc.edgeX ~= nil or desc.edgeZ ~= nil
	end
	item.desc = desc
	return item
end

-- Builds the list of items for a list of descriptors (same order).
buildItems = function(descriptors, ctx)
	local items = {}
	for i = 1, #descriptors do
		items[i] = buildItem(descriptors[i], ctx)
	end
	return items
end

-- Wires `next` pointers so evaluation is a loop; a select's branches continue into the select's own `next`.
-- Returns the first item of the list (or `tail` when the list is empty).
local function link(items, tail)
	local head = tail
	for i = #items, 1, -1 do
		local item = items[i]
		item.next = head
		if item.select then
			item.ahead = link(item.a, head)
			item.bhead = link(item.b, head)
		end
		head = item
	end
	return head
end

-- Brings a position that a step just produced back into the map, by that step's own out-of-bounds rule per axis.
-- Params: node (an item), x, z, mapWidth, mapHeight. Returns x, z.
local function foldPoint(node, x, z, mapWidth, mapHeight)
	if node.edgeX then
		x = edgeFold(x, mapWidth, node.edgeX)
	end
	if node.edgeZ then
		z = edgeFold(z, mapHeight, node.edgeZ)
	end
	return x, z
end

-- Blended mapping from `node` to the end of the chain. Walks the chain from the position (x, z) carrying a
-- weight; wherever a step offers two taps, the second one is followed recursively with its share of the weight.
-- Every finished path appends one tap (srcX, srcZ, weight) to `taps` (scratch buffer with n, x, z, w, W, H).
-- A step that has an out-of-bounds rule (desc.edgeX / edgeZ) folds its result back into the map before the next step
-- reads it. Positions outside the map after the last step are reflected back inside (mirror repeat, see mirrorAxis)
-- instead of clamped: clamping smears the border row across the whole overshoot, which shows up as stretched streaks.
local function walk(node, x, z, weight, taps)
	local mapWidth, mapHeight = taps.W, taps.H
	while node do
		if node.select then
			local maskWeight = node.mask(x, z)
			if maskWeight <= 0 then
				node = node.ahead
			elseif maskWeight >= 1 then
				node = node.bhead
			else
				walk(node.bhead, x, z, weight * maskWeight, taps)
				weight = weight * (1 - maskWeight)
				node = node.ahead
			end
		elseif node.multi then
			-- a step with several weighted taps (tile seam blending)
			local tapList = node.multi(x, z)
			for k = 2, #tapList do
				local tapX, tapZ = tapList[k][1], tapList[k][2]
				if node.hasEdge then
					tapX, tapZ = foldPoint(node, tapX, tapZ, mapWidth, mapHeight)
				end
				walk(node.next, tapX, tapZ, weight * tapList[k][3], taps)
			end
			weight = weight * tapList[1][3]
			x = tapList[1][1]
			z = tapList[1][2]
			if node.hasEdge then
				x, z = foldPoint(node, x, z, mapWidth, mapHeight)
			end
			node = node.next
		else
			local tapAX, tapAZ, weightA, tapBX, tapBZ = node.f(x, z)
			if tapBX == nil then
				tapBX = x
				tapBZ = z
			end
			if node.hasEdge then
				tapAX, tapAZ = foldPoint(node, tapAX, tapAZ, mapWidth, mapHeight)
				tapBX, tapBZ = foldPoint(node, tapBX, tapBZ, mapWidth, mapHeight)
			end
			if weightA >= 1 then
				x = tapAX
				z = tapAZ
			elseif weightA <= 0 then
				x = tapBX
				z = tapBZ
			else
				walk(node.next, tapAX, tapAZ, weight * weightA, taps)
				weight = weight * (1 - weightA)
				x = tapBX
				z = tapBZ
			end
			node = node.next
		end
	end
	local tapCount = taps.n + 1
	taps.n = tapCount
	taps.x[tapCount] = mirrorAxis(x, taps.W)
	taps.z[tapCount] = mirrorAxis(z, taps.H)
	taps.w[tapCount] = weight
end

-- The positions a step's out-of-bounds rule can have folded onto `point`: the point itself and its images outside the map
-- (mirror: the reflections -x and 2W - x; repeat: the shifts x - W and x + W), per axis, combined. A step without an
-- out-of-bounds rule returns just the point.
local function foldImages(item, point, mapWidth, mapHeight)
	if not item.hasEdge then
		return { point }
	end
	local function axis(u, size, mode)
		if mode == "repeat" then
			return { u, u - size, u + size }
		elseif mode then
			return { u, -u, 2 * size - u }
		end
		return { u }
	end
	local xs, zs = axis(point[1], mapWidth, item.edgeX), axis(point[2], mapHeight, item.edgeZ)
	local images = {}
	for i = 1, #xs do
		for j = 1, #zs do
			images[#images + 1] = (i == 1 and j == 1) and point or { xs[i], zs[j] }
		end
	end
	return images
end

-- Inverts one chain item: given a list of points, returns those points plus every candidate position that the
-- item could map onto them (a select item recurses into both branches, last step first). A step with an out-of-bounds
-- rule can have produced any of the images its rule folded onto the point, so those are inverted too.
local function preStep(item, points, mapWidth, mapHeight)
	local results = {}
	for i = 1, #points do
		local point = points[i]
		if item.select then
			local pointsA = { point }
			local pointsB = { point }
			for j = #item.a, 1, -1 do
				pointsA = preStep(item.a[j], pointsA, mapWidth, mapHeight)
			end
			for j = #item.b, 1, -1 do
				pointsB = preStep(item.b[j], pointsB, mapWidth, mapHeight)
			end
			for j = 1, #pointsA do
				results[#results + 1] = pointsA[j]
			end
			for j = 1, #pointsB do
				results[#results + 1] = pointsB[j]
			end
		else
			local images = foldImages(item, point, mapWidth, mapHeight)
			for k = 1, #images do
				results[#results + 1] = images[k]
				if item.cand then
					item.cand(images[k][1], images[k][2], results)
				end
			end
		end
		if #results >= MAX_CANDIDATES then
			break
		end
	end
	return results
end

--------------------------------------------------------------------------------
-- public API
--------------------------------------------------------------------------------

local Transform = {}
Transform.__index = Transform

-- Creates a transform from a list of step descriptors for a map of mapWidth x mapHeight elmos.
function Transform.new(descriptors, mapWidth, mapHeight)
	local ctx = { W = mapWidth, H = mapHeight }
	local items = buildItems(descriptors, ctx)
	local self = setmetatable({
		descs = descriptors,
		W = mapWidth,
		H = mapHeight,
		items = items,
		head = link(items, nil),
		scratch = { n = 0, x = {}, z = {}, w = {}, W = mapWidth, H = mapHeight },
	}, Transform)
	return self
end

-- Hard (dominant branch) mapping from `node` to the end of the chain, reflected into the map.
-- Returns srcX, srcZ for the output position (x, z).
local function mapNode(node, x, z, mapWidth, mapHeight)
	while node do
		if node.select then
			if node.mask(x, z) >= 0.5 then
				node = node.bhead
			else
				node = node.ahead
			end
		else
			local tapAX, tapAZ, weightA, tapBX, tapBZ = node.f(x, z)
			if tapBX == nil then
				tapBX = x
				tapBZ = z
			end
			if node.hasEdge then
				tapAX, tapAZ = foldPoint(node, tapAX, tapAZ, mapWidth, mapHeight)
				tapBX, tapBZ = foldPoint(node, tapBX, tapBZ, mapWidth, mapHeight)
			end
			if weightA >= 0.5 then
				x = tapAX
				z = tapAZ
			else
				x = tapBX
				z = tapBZ
			end
			node = node.next
		end
	end
	return mirrorAxis(x, mapWidth), mirrorAxis(z, mapHeight)
end

-- Hard (dominant branch) mapping: use for discrete data such as features, type maps, start boxes.
-- Takes an output position, returns the source position (srcX, srcZ) it reads from.
function Transform:map(outX, outZ)
	return mapNode(self.head, outX, outZ, self.W, self.H)
end

-- Blended mapping of an output position: returns count, xs, zs, ws. xs[i], zs[i] are source positions and ws[i]
-- their weights. Arrays are reused between calls; weights sum to 1.
function Transform:taps(outX, outZ)
	local taps = self.scratch
	taps.n = 0
	walk(self.head, outX, outZ, 1, taps)
	return taps.n, taps.x, taps.z, taps.w
end

-- All positions p inside the map with map(p) ~= (srcX, srcZ): where something at (srcX, srcZ) must be copied to.
-- tolerance (elmos, default 2) is how close map(p) has to land to the source position.
-- Returns a list of { outX, outZ } points.
function Transform:preimages(srcX, srcZ, tolerance)
	tolerance = tolerance or 2
	local mapWidth = self.W
	local mapHeight = self.H
	local points = {}
	local lastItem = self.items[#self.items]
	if lastItem and lastItem.hasEdge then
		-- the last step folds its result into the map itself (its own images are added when it is inverted)
		points[1] = { srcX, srcZ }
	else
		-- the final reflection into the map has up to 9 candidate pre-images of (srcX, srcZ) just outside it
		for _, candX in ipairs({ srcX, -srcX, 2 * mapWidth - srcX }) do
			for _, candZ in ipairs({ srcZ, -srcZ, 2 * mapHeight - srcZ }) do
				points[#points + 1] = { candX, candZ }
			end
		end
	end
	for i = #self.items, 1, -1 do
		local item = self.items[i]
		points = preStep(item, points, mapWidth, mapHeight)
		-- The input of this step is the output of the step before it (or an output position, for the first step). When
		-- that step folds its result into the map, or is the closing symmetry (an exact involution of the map), the input
		-- lies inside the map: candidates outside it are dropped now instead of being tested through the whole chain.
		local previous = self.items[i - 1]
		if i == 1 or (previous and not previous.select and (previous.hasEdge or previous.desc.closing)) then
			local margin = 1e-3
			local inside = {}
			for j = 1, #points do
				local candX, candZ = points[j][1], points[j][2]
				if candX >= -margin and candX <= mapWidth + margin and candZ >= -margin and candZ <= mapHeight + margin then
					inside[#inside + 1] = points[j]
				end
			end
			points = inside
		end
		-- keep only candidates that really land on (srcX, srcZ) through steps i..n, so the set never blows up
		local kept = {}
		local seen = {}
		for j = 1, #points do
			local candX = points[j][1]
			local candZ = points[j][2]
			local mappedX, mappedZ = mapNode(item, candX, candZ, mapWidth, mapHeight)
			if abs(mappedX - srcX) <= tolerance and abs(mappedZ - srcZ) <= tolerance then
				local key = floor(candX / 2) .. ":" .. floor(candZ / 2)
				if not seen[key] then
					seen[key] = true
					kept[#kept + 1] = points[j]
				end
			end
		end
		points = kept
	end
	local result = {}
	for i = 1, #points do
		local outX = points[i][1]
		local outZ = points[i][2]
		if outX >= 0 and outX <= self.W and outZ >= 0 and outZ <= self.H then
			result[#result + 1] = points[i]
		end
	end
	return result
end

-- Is the neighbourhood of the output position (outX, outZ) shown as a faithful copy of one place of the source map?
-- Samples a disc of the given radius: every sample must be a single hard tap (no cross-fade band), and the mapping
-- must be one affine map over the whole disc (so no seam, fold line, tile edge or map-edge fold cuts through it).
-- Used to keep metal spots / geo vents whole.
-- tolerance (elmos, default 3) is the allowed deviation of a sample from the affine fit.
function Transform:isClean(outX, outZ, radius, tolerance)
	tolerance = tolerance or 3
	-- sample offsets are cached per radius
	local patterns = self.cleanPatterns
	if not patterns then
		patterns = {}
		self.cleanPatterns = patterns
	end
	local offsets = patterns[radius]
	if not offsets then
		-- the first three samples span the affine map: centre, +x direction, +z direction
		offsets = { { 0, 0 }, { radius, 0 }, { 0, radius } }
		for k = 0, 7 do
			local angle = k * pi / 4 + 0.2
			offsets[#offsets + 1] = { radius * cos(angle), radius * sin(angle) }
		end
		for k = 0, 5 do
			local angle = k * pi / 3 + 0.6
			offsets[#offsets + 1] = { 0.5 * radius * cos(angle), 0.5 * radius * sin(angle) }
		end
		patterns[radius] = offsets
	end
	local srcXs = {}
	local srcZs = {}
	for i = 1, #offsets do
		local tapCount, tapXs, tapZs = self:taps(outX + offsets[i][1], outZ + offsets[i][2])
		if tapCount ~= 1 then
			return false
		end
		srcXs[i] = tapXs[1]
		srcZs[i] = tapZs[1]
	end
	-- linear part of the map fitted through the first three samples: (outX, outZ) offset -> (srcX, srcZ) offset
	local m11 = (srcXs[2] - srcXs[1]) / radius
	local m21 = (srcZs[2] - srcZs[1]) / radius
	local m12 = (srcXs[3] - srcXs[1]) / radius
	local m22 = (srcZs[3] - srcZs[1]) / radius
	for i = 4, #offsets do
		local offsetX = offsets[i][1]
		local offsetZ = offsets[i][2]
		if
			abs(srcXs[i] - (srcXs[1] + m11 * offsetX + m12 * offsetZ)) > tolerance
			or abs(srcZs[i] - (srcZs[1] + m21 * offsetX + m22 * offsetZ)) > tolerance
		then
			return false
		end
	end
	return true
end

-- Local linearisation of map() around the output position (outX, outZ) using central differences with step epsilon
-- (default 4 elmos). Returns the Jacobian entries dsrcX/doutX, dsrcX/doutZ, dsrcZ/doutX, dsrcZ/doutZ.
function Transform:jacobian(outX, outZ, epsilon)
	epsilon = epsilon or 4
	local plusXSrcX, plusXSrcZ = self:map(outX + epsilon, outZ)
	local minusXSrcX, minusXSrcZ = self:map(outX - epsilon, outZ)
	local plusZSrcX, plusZSrcZ = self:map(outX, outZ + epsilon)
	local minusZSrcX, minusZSrcZ = self:map(outX, outZ - epsilon)
	local invStep = 1 / (2 * epsilon)
	return (plusXSrcX - minusXSrcX) * invStep,
		(plusZSrcX - minusZSrcX) * invStep,
		(plusXSrcZ - minusXSrcZ) * invStep,
		(plusZSrcZ - minusZSrcZ) * invStep
end

-- Flat float program for a shader interpreter (see shader_assemble.lua). 20 floats per node, 5 slots of 4:
--   slot 0: kind, next, ahead, bhead   (node references are 1-based, 0 = end of chain)
--           kind = kindId + 16 * edgeCode: the step's out-of-bounds rule, edgeCode = edgeX + 3 * edgeZ with each axis
--           0 = none (a position may leave the map), 1 = mirror, 2 = repeat
--   slots 1-4: kind specific parameters (filled by the pack function of each transform)
Transform.NODE_STRIDE = 20
Transform.MAX_NODES = 20

-- shader kind code of the select combinator (the other codes are the kindId of each transform)
local SELECT_KIND_ID = 6

-- The shader's number of a step's out-of-bounds rule on one axis: 0 = none, 1 = mirror, 2 = repeat.
local function edgeNumber(mode)
	if mode == "repeat" then
		return 2
	elseif mode then
		return 1
	end
	return 0
end

-- Flattens the node graph into the shader program. Returns the float array (1-based, MAX_NODES * NODE_STRIDE
-- entries) and the number of nodes used. Raises an error for kinds / options the shader cannot run.
function Transform:program()
	-- number the nodes (list order = node reference, 1-based)
	local list = {}
	local index = {}
	local function assign(node)
		if node == nil or index[node] then
			return
		end
		list[#list + 1] = node
		index[node] = #list
		assign(node.next)
		if node.select then
			assign(node.ahead)
			assign(node.bhead)
		end
	end
	assign(self.head)
	if #list > Transform.MAX_NODES then
		error("map randomizer transform: too many nodes for the shader program (" .. #list .. ")")
	end

	-- node reference for the program (0 = end of chain)
	local function ref(node)
		return node and index[node] or 0
	end

	local prog = {}
	for i = 1, Transform.MAX_NODES * Transform.NODE_STRIDE do
		prog[i] = 0
	end

	for nodeIndex, node in ipairs(list) do
		local desc = node.desc
		local base = (nodeIndex - 1) * Transform.NODE_STRIDE
		local slot = {}
		for slotIndex = 1, 5 do
			slot[slotIndex] = { 0, 0, 0, 0 }
		end
		local isSelect = desc.kind == "select"
		local transform = Registry.byName[desc.kind]
		if not isSelect and not (transform and transform.pack) then
			error("map randomizer transform: '" .. tostring(desc.kind) .. "' has no shader port yet")
		end
		local edgeCode = isSelect and 0 or (edgeNumber(desc.edgeX) + 3 * edgeNumber(desc.edgeZ))
		slot[1] = { (isSelect and SELECT_KIND_ID or transform.kindId) + 16 * edgeCode, ref(node.next), ref(node.ahead), ref(node.bhead) }

		if isSelect then
			local mask = desc.mask
			if mask.kind == "disc" then
				slot[2] = { 2, mask.band or 0, 0, 0 }
				slot[3] = { mask.cx, mask.cz, mask.r, 0 }
			else
				slot[2] = { 1, mask.band or 0, mask.sign or 1, 0 }
				slot[3] = { mask.px, mask.pz, cos(mask.angle), sin(mask.angle) }
			end
		else
			transform.pack(desc, node, slot)
		end

		for slotIndex = 1, 5 do
			for component = 1, 4 do
				prog[base + (slotIndex - 1) * 4 + component] = slot[slotIndex][component]
			end
		end
	end

	return prog, #list
end

-- Short exact fingerprint of a descriptor list; two sides that print the same value built the same transform.
-- Two small rolling hashes (every product stays below 2^24, so float32 Lua numbers compute them exactly).
function Transform.signature(descriptors)
	-- deterministic serialisation: numbers with 9 significant digits, table keys in sorted order
	local function serialize(value)
		local valueType = type(value)
		if valueType == "number" then
			return string.format("%.9g", value)
		elseif valueType == "table" then
			local keys = {}
			for key in pairs(value) do
				keys[#keys + 1] = key
			end
			table.sort(keys, function(keyA, keyB)
				return tostring(keyA) < tostring(keyB)
			end)
			local fields = {}
			for i = 1, #keys do
				fields[i] = tostring(keys[i]) .. "=" .. serialize(value[keys[i]])
			end
			return "{" .. table.concat(fields, ",") .. "}"
		end
		return tostring(value)
	end
	local text = serialize(descriptors)
	local hash1 = 7
	local hash2 = 11
	for i = 1, #text do
		local byte = text:byte(i)
		hash1 = (hash1 * 31 + byte) % 65521
		hash2 = (hash2 * 37 + byte) % 65519
	end
	return string.format("%05d%05d/%d", hash1, hash2, #text)
end

-- Human-readable one-line summary of a descriptor list, e.g. for logs: steps joined by " > ".
-- A registered kind prints through its own describe(desc); other kinds print their name and angle.
function Transform.describe(descriptors)
	local parts = {}
	for i = 1, #descriptors do
		local desc = descriptors[i]
		local transform = Registry.byName[desc.kind]
		if desc.kind == "select" then
			parts[i] = "select("
				.. desc.mask.kind
				.. ": ["
				.. Transform.describe(desc.a or {})
				.. "] | ["
				.. Transform.describe(desc.b or {})
				.. "])"
		elseif transform and transform.describe then
			parts[i] = transform.describe(desc)
			-- an out-of-bounds rule that wraps is named; mirroring is the unremarkable one
			local repeats = (desc.edgeX == "repeat" and "x" or "") .. (desc.edgeZ == "repeat" and "z" or "")
			if repeats ~= "" then
				parts[i] = parts[i] .. "{" .. repeats .. " repeat}"
			end
		else
			parts[i] = desc.kind
				.. string.format("(%.0f deg)", (desc.angle or 0) * 180 / pi)
				.. (desc.closing and ("[closing " .. desc.closing .. "]") or "")
		end
	end
	return table.concat(parts, " > ")
end

return Transform
