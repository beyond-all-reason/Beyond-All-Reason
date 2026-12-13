local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "Attack Targets",
		desc = "Moves through a shared target list using one ordinary attack at a time",
		author = "BAR",
		date = "2026-08-26",
		license = "GNU GPL, v2 or later",
		layer = 1,
		enabled = true,
	}
end

local CMD_ATTACK_TARGETS = GameCMD.ATTACK_TARGETS

if gadgetHandler:IsSyncedCode() then
	local spGiveOrderToUnit = Spring.GiveOrderToUnit

	local canAttack = {}
	for unitDefID, unitDef in pairs(UnitDefs) do
		canAttack[unitDefID] = unitDef.canAttack
	end

	local commandDescription = {
		id = CMD_ATTACK_TARGETS,
		type = CMDTYPE.ICON,
		name = "Attack Targets",
		action = "attacktargets",
		cursor = "Attack",
		tooltip = "Attack an ordered list of units",
		hidden = true,
		queueing = true,
	}

	-- Native orders preserve admission filters, carrier callbacks and target
	-- deletion during construction, before the unit can run CommandFallback.
	local function giveNativeAttacks(unitID, targetIDs, cmdOptions)
		local coded = cmdOptions.coded or 0
		if cmdOptions.meta and not cmdOptions.shift then
			for index = #targetIDs, 1, -1 do
				spGiveOrderToUnit(unitID, CMD.INSERT, { 0, CMD.ATTACK, coded, targetIDs[index] }, CMD.OPT_ALT)
			end
			return
		end
		for index = 1, #targetIDs do
			local options = coded
			if index > 1 then
				options = math.bit_or(coded, CMD.OPT_SHIFT)
			end
			spGiveOrderToUnit(unitID, CMD.ATTACK, { targetIDs[index] }, options)
		end
	end

	function gadget:AllowCommand(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOptions)
		if cmdID ~= CMD_ATTACK_TARGETS then
			return true
		end
		if canAttack[unitDefID] then
			giveNativeAttacks(unitID, cmdParams, cmdOptions)
		end
		return false
	end

	function gadget:UnitCreated(unitID, unitDefID)
		if canAttack[unitDefID] then
			Spring.InsertUnitCmdDesc(unitID, commandDescription)
		end
	end

	function gadget:Initialize()
		gadgetHandler:RegisterCMDID(CMD_ATTACK_TARGETS)
		if Spring.RegisterCommand then
			Spring.RegisterCommand(CMD_ATTACK_TARGETS, { movement = true, attack = true })
		end
		gadgetHandler:RegisterAllowCommand(CMD_ATTACK_TARGETS)
	end
else
	function gadget:Initialize()
		-- Set Target owns rendering for both the active target and the remainder
		-- of this list, so generic command drawing must not interpret unit IDs as
		-- XYZ coordinates.
		Spring.SetCustomCommandDrawData(CMD_ATTACK_TARGETS, nil)
	end
end
