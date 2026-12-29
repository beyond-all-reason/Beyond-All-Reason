---
--- Named fields of unit and feature loadout entries, in the order validation reports them.
---

local Types = VFS.Include("luarules/mission_api/parameter_types.lua").Types

local unitEntryFields = {
	{ name = "position", type = Types.Position, required = true },
	{ name = "unitDefName", type = Types.UnitDefName, required = true },
	{ name = "teamName", type = Types.TeamName, required = true },
	{ name = "orientation", type = Types.FacingOrDirection },
	{ name = "unitName", type = Types.String },
	{ name = "color", type = Types.Color },
	{ name = "construction", type = Types.Boolean },
	{ name = "quantity", type = Types.Number },
	{ name = "spacing", type = Types.Number },
	{ name = "neutral", type = Types.Boolean },
	{ name = "orders", type = Types.Orders },
	{ name = "passengers", type = Types.Passengers }, -- aboard this transport from the start, on its team
}

local passengerFields = {
	{ name = "unitDefName", type = Types.UnitDefName, required = true },
	{ name = "unitName", type = Types.String },
}

local featureEntryFields = {
	{ name = "position", type = Types.Position, required = true },
	{ name = "featureDefName", type = Types.FeatureDefName, required = true },
	{ name = "orientation", type = Types.FacingOrDirection },
	{ name = "featureName", type = Types.String },
}

return {
	UnitEntryFields = unitEntryFields,
	PassengerFields = passengerFields,
	FeatureEntryFields = featureEntryFields,
}
