local ADDON, ns = ...

-- Settings.lua: the account-wide saved variable GamepadExtraBarsDB, its defaults,
-- and validated getters/setters. Nothing here knows about frames; callers re-apply
-- settings themselves (the slash command calls into ns.flyout).
--
-- Public API (ns.settings): db, Get, Visibility, TapWindow, CombatTap, Opacity,
-- Scale, Position, SetTapWindow, SetVisibility, SetCombatTap, SetOpacity, SetScale,
-- ResetPositions, SavePosition.

local settings = {}
ns.settings = settings

-- Default settings. Any key missing from the saved DB is filled in from here on load.
local defaults = {
 tapWindow = ns.tapDefault,  -- ms between the two presses
 visibility = 'afterUse',    -- held | afterUse | always
 combatTap = true,           -- secure double-tap sampling in combat
 opacity = 1,                -- alpha of a flyout that is shown but not active
 scale = 1,
 positions = {},             -- [side name] = {x = fraction of screen width, y = fraction of screen height}
}

--- Deep copy. Used so each saved DB gets its own copy of nested default tables
--- (like `positions`) instead of sharing the one in `defaults`.
---@param value any
---@return any
local function Copy(value)
 if type(value) ~= 'table' then return value end
 local result = {}
 for key, v in pairs(value) do result[key] = Copy(v) end
 return result
end

--- Creates/repairs `GamepadExtraBarsDB`: adds any missing defaults and makes sure
--- `positions` is a table, then exposes it as settings.db. Called once, after our
--- saved variables have been loaded from disk.
local function InitializeDatabase()
 if type(GamepadExtraBarsDB) ~= 'table' then GamepadExtraBarsDB = {} end
 local db = GamepadExtraBarsDB
 for key, value in pairs(defaults) do
  if db[key] == nil then db[key] = Copy(value) end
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

--- Normalized visibility setting: 'held' (only while holding), 'afterUse' (stays
--- visible once used) or 'always'. Anything unrecognized becomes 'afterUse'.
---@return string
function settings.Visibility()
 local value = settings.Get().visibility
 if value == 'held' or value == 'always' then return value end
 return 'afterUse'
end

--- Double-tap window in ms, clamped to [ns.tapMin, ns.tapMax] and rounded to 10.
---@return number
function settings.TapWindow()
 local value = settings.Get().tapWindow
 if type(value) ~= 'number' or value ~= value then return ns.tapDefault end
 return math.floor(math.max(ns.tapMin, math.min(ns.tapMax, value)) / 10 + .5) * 10
end

--- Whether the combat double-tap setting is on (it defaults to on).
---@return boolean
function settings.CombatTap()
 return settings.Get().combatTap ~= false
end

--- Alpha of a flyout that is shown but not active.
---@return number
function settings.Opacity()
 return settings.Get().opacity or 1
end

---@return number
function settings.Scale()
 return settings.Get().scale or 1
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

--- Stores the tap window rounded to 10 ms. Callers clamp it first.
---@param ms number
function settings.SetTapWindow(ms)
 settings.db.tapWindow = math.floor(ms / 10 + .5) * 10
end

--- Accepts 'held', 'afteruse' or 'always' (any case); anything else is ignored.
---@param text string
function settings.SetVisibility(text)
 local mode = text:lower()
 if mode == 'held' then settings.db.visibility = 'held'
 elseif mode == 'afteruse' then settings.db.visibility = 'afterUse'
 elseif mode == 'always' then settings.db.visibility = 'always' end
end

---@param enabled boolean
function settings.SetCombatTap(enabled)
 settings.db.combatTap = enabled
end

---@param value number
function settings.SetOpacity(value)
 settings.db.opacity = value
end

---@param value number
function settings.SetScale(value)
 settings.db.scale = value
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
 db.positions = db.positions or {}
 db.positions[name] = {x = x, y = y}
 return true
end
