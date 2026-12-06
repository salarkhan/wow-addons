local ADDON, ns = ...

-- Settings.lua: the account-wide saved variable GamepadQuickBarsDB, its defaults,
-- and validated getters/setters. Nothing here knows about frames; callers re-apply
-- settings themselves (the slash command calls into ns.flyout).
--
-- Public API (ns.settings): db, Get, Visibility, TapWindow, CombatTap, Opacity,
-- Scale, Position, SetTapWindow, SetVisibility, SetCombatTap, SetOpacity, SetScale,
-- ResetPositions, SavePosition.
--
-- "Saved variables" are globals listed in the .toc (## SavedVariables) that WoW
-- writes to disk on logout and loads back just before this addon's ADDON_LOADED
-- event. Anything can end up in them (old versions, hand edits), so every getter
-- validates and clamps what it reads, and every setter clamps what it stores.

local settings = {}
ns.settings = settings

-- Default settings. Any key missing from the saved DB is filled in from here on load.
local defaults = {
 tapWindow = ns.tapDefault,  -- ms between the two presses
 visibility = 'held',        -- held | always
 combatTap = true,           -- secure double-tap sampling in combat
 opacity = 1,                -- alpha of a flyout that is shown but not active
 scale = 1,
 positions = {},             -- [side name] = {x = fraction of screen width, y = fraction of screen height}
}

-- Allowed ranges for the number settings.
local opacityMin, opacityMax = 0, 1
local scaleMin, scaleMax = .5, 2

--- `value` clamped to [min, max], or `default` if it isn't a real number (NaN included).
local function Clamp(value, min, max, default)
 if type(value) ~= 'number' or value ~= value then return default end
 return math.max(min, math.min(max, value))
end

--- Creates/repairs `GamepadQuickBarsDB`: adds any missing defaults and makes sure
--- `positions` is a table of its own, then exposes it as settings.db. Called once,
--- after our saved variables have been loaded from disk.
local function InitializeDatabase()
 if type(GamepadQuickBarsDB) ~= 'table' then GamepadQuickBarsDB = {} end
 local db = GamepadQuickBarsDB
 for key, value in pairs(defaults) do
  if db[key] == nil and key ~= 'positions' then db[key] = value end
 end
 if type(db.positions) ~= 'table' then db.positions = {} end
 settings.db = db
end

-- Waits for our own ADDON_LOADED (the point where saved variables are available),
-- initializes the DB once, then unregisters itself.
local loader = CreateFrame('Frame')
loader:RegisterEvent('ADDON_LOADED')
loader:SetScript('OnEvent', function(self, _, name)
 if name ~= ADDON then return end
 self:UnregisterEvent('ADDON_LOADED')
 InitializeDatabase()
end)

--- The live settings table. Returns the defaults if called before the DB is
--- initialized, so callers never have to nil-check.
---@return table
function settings.Get()
 return settings.db or defaults
end

--- Normalized visibility setting: 'held' (only while the flyout is held) or
--- 'always'. Anything else, including the retired 'afterUse', becomes 'held'.
---@return string
function settings.Visibility()
 if settings.Get().visibility == 'always' then return 'always' end
 return 'held'
end

--- Double-tap window in ms, clamped to [ns.tapMin, ns.tapMax] and rounded to 10.
---@return number
function settings.TapWindow()
 return math.floor(Clamp(settings.Get().tapWindow, ns.tapMin, ns.tapMax, ns.tapDefault) / 10 + .5) * 10
end

--- Whether the combat double-tap setting is on (it defaults to on).
---@return boolean
function settings.CombatTap()
 return settings.Get().combatTap ~= false
end

--- Alpha of a flyout that is shown but not active, 0-1.
---@return number
function settings.Opacity()
 return Clamp(settings.Get().opacity, opacityMin, opacityMax, 1)
end

--- Flyout size multiplier, 0.5-2.
---@return number
function settings.Scale()
 return Clamp(settings.Get().scale, scaleMin, scaleMax, 1)
end

--- The saved position for a side as fractions of the screen, or nothing if there
--- is no valid one.
---@param name string  side name ('left' | 'right')
---@return number|nil x
---@return number|nil y
function settings.Position(name)
 local positions = settings.Get().positions
 local pos = positions and positions[name]
 if type(pos) == 'table' and type(pos.x) == 'number' and type(pos.y) == 'number' then return pos.x, pos.y end
end

--- Stores the tap window, clamped and rounded to 10 ms.
---@param ms number
function settings.SetTapWindow(ms)
 settings.db.tapWindow = math.floor(Clamp(ms, ns.tapMin, ns.tapMax, ns.tapDefault) / 10 + .5) * 10
end

--- Accepts 'held' or 'always' (any case); anything else is ignored.
---@param text string
function settings.SetVisibility(text)
 local mode = text:lower()
 if mode == 'held' or mode == 'always' then settings.db.visibility = mode end
end

---@param enabled boolean
function settings.SetCombatTap(enabled)
 settings.db.combatTap = enabled
end

---@param value number  clamped to 0-1
function settings.SetOpacity(value)
 settings.db.opacity = Clamp(value, opacityMin, opacityMax, 1)
end

---@param value number  clamped to 0.5-2
function settings.SetScale(value)
 settings.db.scale = Clamp(value, scaleMin, scaleMax, 1)
end

--- Forgets every saved flyout position.
function settings.ResetPositions()
 settings.db.positions = {}
end

--- Saves where the user dragged a side's flyout, as fractions of the screen.
--- Returns false (and saves nothing) before the DB exists.
---@param name string  side name
---@param x number
---@param y number
---@return boolean
function settings.SavePosition(name, x, y)
 local db = settings.db
 if not db then return false end
 db.positions[name] = {x = x, y = y}
 return true
end
