-- Call-in order of the gadget handler: by layer, then by name.

local GadgetOrder = {}

---@param gadgets table[] each with a GetInfo
---@return table[] gadgets the same list, sorted in place
function GadgetOrder.sort(gadgets)
	table.sort(gadgets, function(a, b)
		local infoA, infoB = a:GetInfo(), b:GetInfo()
		local layerA, layerB = infoA.layer or 0, infoB.layer or 0
		if layerA ~= layerB then
			return layerA < layerB
		end

		return infoA.name < infoB.name
	end)

	return gadgets
end

return GadgetOrder
