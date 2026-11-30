---@meta

---@class Widget : Addon, RulesUnsyncedCallins
---@field [string] any
---@field MousePress fun(self, x: number, y: number, button: number, ...: any): (boolean|integer)?
---What the player does with the interface, by element (luaui/barwidgets.lua "Interface events").
---@field InterfaceEvent fun(self, kind: string, id: string, detail: any)?
---@see Callins
---@see UnsyncedCallins

---@type Widget
---@diagnostic disable-next-line: lowercase-global
widget = nil

---Shared table for widgets.
WG = {}
