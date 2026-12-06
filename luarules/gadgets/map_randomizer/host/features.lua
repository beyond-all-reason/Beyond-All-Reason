-- Synced: moves the map's features to follow the transform. The kernel says where every feature goes (plan:feature);
-- this file creates and removes them, and keeps track of the ones other gadgets create later.

return function(host)
	local common = host.common
	local echo = common.echo

	local Features = {}
	Features.__index = Features

	-- Params: plan = the accepted plan.
	function Features.new(plan)
		return setmetatable({
			plan = plan,
			setupPhase = true, -- features created by other gadgets before the game starts are transformed too
			isPlacing = false, -- true while we create a feature ourselves, so FeatureCreated ignores it
			handled = {}, -- feature ids already transformed (or created by us)
			stats = { hook = 0, existing = 0, late = 0, kept = 0, retired = 0, created = 0 },
			sweepDone = false,
		}, Features)
	end

	-- Creates one feature on the (new) ground and tilts it to the terrain normal.
	function Features:place(featureDefName, outX, outZ, heading, teamId)
		local outY = Spring.GetGroundHeight(outX, outZ)
		self.isPlacing = true
		local featureId = Spring.CreateFeature(featureDefName, outX, outY, outZ, heading, teamId)
		self.isPlacing = false
		if not featureId then
			return
		end
		self.handled[featureId] = true
		self.stats.created = self.stats.created + 1
		local normalX, normalY, normalZ = Spring.GetGroundNormal(outX, outZ)
		if Spring.SetFeatureHeadingAndUpDir then
			Spring.SetFeatureHeadingAndUpDir(featureId, heading, normalX or 0, normalY or 1, normalZ or 0)
		end
	end

	-- Before the first simulation frame the renderer ignores moves and deletions, so an original that has
	-- to change is hidden and replaced by freshly created features (those are drawn where they are created).
	function Features:retire(featureId)
		-- drawing is controlled from unsynced code only
		Spring.SetFeatureRulesParam(featureId, common.PARAM.RETIRED, 1, { public = true })
		SendToUnsynced(common.MSG_RETIRE, featureId)
		Spring.SetFeatureNoSelect(featureId, true)
		-- widgets that mark reclaimable features skip a feature without resources
		pcall(Spring.SetFeatureResources, featureId, 0, 0, 0, 0)
		if Spring.SetFeatureBlocking then
			Spring.SetFeatureBlocking(featureId, false, false, false, false, false)
		end
		Spring.DestroyFeature(featureId)
		self.stats.retired = self.stats.retired + 1
	end

	-- Every feature is replaced by one feature at each position that maps onto it (none = it disappears).
	-- Params: featureId = a feature at its original (source) position.
	function Features:transform(featureId)
		self.handled[featureId] = true
		local featureDefId = Spring.GetFeatureDefID(featureId)
		local featureDef = featureDefId and FeatureDefs[featureDefId]
		local srcX, _, srcZ = Spring.GetFeaturePosition(featureId)
		if not featureDef or not srcX then
			return
		end
		local teamId = Spring.GetFeatureTeam(featureId)
		local heading = Spring.GetFeatureHeading(featureId) or 0

		local result = self.plan:feature({ x = srcX, z = srcZ, heading = heading })
		-- an original that already sits where the transform wants it (same orientation) is left alone
		if result.keep then
			self.stats.kept = self.stats.kept + 1
		else
			self:retire(featureId)
		end
		for i = 1, #result.targets do
			local target = result.targets[i]
			self:place(featureDef.name, target[1], target[2], target[3], teamId)
		end
	end

	-- Transforms every feature that exists now and was not handled yet. Returns how many features existed.
	function Features:transformExisting()
		local featureIds = Spring.GetAllFeatures()
		for i = 1, #featureIds do
			if not self.handled[featureIds[i]] then
				self:transform(featureIds[i])
			end
		end
		return #featureIds
	end

	-- Logs how features were caught and handled so far. Params: label = when this report is made.
	function Features:report(label)
		local stats = self.stats
		echo(string.format(
			"features (%s): %d at load, %d caught on creation, %d caught late | %d kept, %d replaced by %d new",
			label, stats.existing, stats.hook, stats.late, stats.kept, stats.retired, stats.created
		))
	end

	-- Safety net: anything that slipped past FeatureCreated (or appeared before the first frame) is handled here.
	-- Runs once; ends the setup phase. Params: label = what triggered it (for the log).
	function Features:endSetup(label)
		if self.sweepDone then
			return
		end
		self.sweepDone = true
		self.setupPhase = false
		local stats = self.stats
		local before = stats.kept + stats.retired
		self:transformExisting()
		stats.late = stats.kept + stats.retired - before
		self:report(label)
	end

	-- Features made by other gadgets after this one loaded (e.g. the map's LuaGaia feature placer).
	function Features:created(featureId)
		if self.setupPhase and not self.isPlacing and not self.handled[featureId] then
			self.stats.hook = self.stats.hook + 1
			self:transform(featureId)
		end
	end

	return Features
end
