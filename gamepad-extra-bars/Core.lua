local ADDON, ns = ...

-- Core.lua: shared plumbing for the addon. Loads first (see the .toc), then
-- CombatTap.lua and Flyout.lua build on what is published on `ns` here.
--
--   * saved-variable setup and defaults  (GamepadExtraBarsDB, ns.Settings)
--   * "is the native gamepad UI usable right now?" checks  (ns.NativeReady, ns.UIBlocked)
--   * the /extrabars slash command, which just tweaks settings
--
-- All three files share one private table, `ns`, handed to each file by the
-- client as the second value of `...` at the top of the file.

--- Returns true if `value` is a "secret value": the client hides some data from
--- addons during combat and any attempt to compare or do math on it errors.
--- Falls back to false on clients that do not have `issecretvalue` at all.
---@param value any
---@return boolean
ns.IsSecret = function(value) return issecretvalue and issecretvalue(value) or false end

--- Inverse of ns.IsSecret. Always check this before using a value read from a
--- native gamepad frame (e.g. `if Safe(x) and x == 1`), otherwise combat can throw.
---@param value any
---@return boolean
local function Safe(value) return not ns.IsSecret(value) end
ns.Safe = Safe

--- Chat-frame print with the addon's colored prefix.
---@param text any  converted with tostring()
function ns.Print(text) print('|cff88ccffGamepad Extra Bars:|r ' .. tostring(text)) end

--- Macro conditional for the secure "combat" state driver, shared by Flyout.lua and
--- CombatTap.lua so both agree on when the flyout is usable. It resolves to:
---   'blocked'   dead, in a vehicle, on an override/possess bar, or in a pet battle
---   'combat'    in combat
---   'peaceful'  otherwise
ns.combatStateMacro = '[@player,dead][vehicleui][overridebar][possessbar][petbattle] blocked; [combat] combat; peaceful'

-- Bounds and default (all in milliseconds) for the double-tap window: how long
-- after the first trigger press the second press still counts as a double tap.
ns.tapMin, ns.tapMax, ns.tapDefault = 100, 400, 280

-- Default settings. Any key missing from the saved DB is filled in from here on load.
local defaults = {
 tapWindow = ns.tapDefault,  -- ms between the two presses
 visibility = 'afterUse',    -- held | afterUse | always
 combatTap = true,           -- secure double-tap sampling in combat
 opacity = 1,                -- alpha of a flyout that is shown but not active
 scale = 1,
 positions = {},             -- [side] = {x = fraction of screen width, y = fraction of screen height}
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

--- Creates/repairs the account-wide saved variable `GamepadExtraBarsDB`: adds any
--- missing defaults and makes sure `positions` is a table, then exposes it as ns.db.
--- Called once, after our saved variables have been loaded from disk.
local function InitializeDatabase()
 if type(GamepadExtraBarsDB) ~= 'table' then GamepadExtraBarsDB = {} end
 local db = GamepadExtraBarsDB
 for key, value in pairs(defaults) do
  if db[key] == nil then db[key] = Copy(value) end
 end
 if type(db.positions) ~= 'table' then db.positions = {} end
 ns.db = db
end

--- The live settings table. Returns the defaults if called before the DB is
--- initialized, so callers never have to nil-check.
---@return table
function ns.Settings()
 return ns.db or defaults
end

--- True when the native Gamepad UI is actually the active input mode and its
--- binding manager exists. CVar `InputDeviceInterfaceStyle` == 1 means "gamepad
--- interface". If this is false the flyout has nothing to hook into.
---@return boolean
function ns.NativeReady()
 local style = C_CVar and C_CVar.GetCVar and C_CVar.GetCVar('InputDeviceInterfaceStyle')
 return Safe(style) and tonumber(style) == 1 and GamepadSharedUtility ~= nil and GamepadSharedUtility.InputBindingManager ~= nil
end

--- True while some other gamepad UI owns the dpad/face buttons, meaning the flyout
--- must NOT grab them. Blocked when any of these hold:
---   1. the native UI is not ready (ns.NativeReady),
---   2. the binding manager has no IsOnlyCoreBindingSetActive, or reports that a
---      non-core binding set is active (a menu/panel pushed its own bindings),
---   3. SmartNavigation (the cursor-style navigation) is shown and focused on a
---      visible button.
--- When unsure (a value is secret or an API is missing) it errs on the side of
--- "blocked" so we never steal input from a menu.
---@return boolean
function ns.UIBlocked()
 if not ns.NativeReady() then return true end
 local manager = GamepadSharedUtility.InputBindingManager
 if type(manager.IsOnlyCoreBindingSetActive) ~= 'function' then return true end
 local core = manager:IsOnlyCoreBindingSetActive()
 if not Safe(core) or core ~= true then return true end
 local nav = SmartNavigation
 if nav and not (nav.IsForbidden and nav:IsForbidden()) and nav:IsShown() and nav.GetCurrentButton then
  local button = nav:GetCurrentButton()
  if button and not (button.IsForbidden and button:IsForbidden()) then
   local visible = button:IsVisible()
   if not Safe(visible) or visible then return true end
  end
 end
 return false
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

--- Parses slash-command input into a number clamped to [min, max].
--- Returns nil (so the caller leaves the setting alone) if it is not a number or is NaN.
---@param text string
---@param min number
---@param max number
---@return number|nil
local function ParseClamped(text, min, max)
 local value = tonumber(text)
 if not value or value ~= value then return end
 return math.max(min, math.min(max, value))
end

local usage = {
 '/extrabars tap <100-400>        double-tap window in ms',
 '/extrabars show held|afterUse|always',
 '/extrabars combat on|off        double-tap detection in combat',
 '/extrabars opacity <0-1>        alpha of a shown-but-inactive flyout',
 '/extrabars scale <0.5-2>',
 '/extrabars reset                default positions',
 '/extrabars status',
}

-- /extrabars <command> <argument>. Each branch validates the argument, writes it
-- to the saved DB, asks Flyout.lua (ns.flyout) to re-apply it, and echoes the
-- resulting value. With no/unknown command it prints the usage list above.
SLASH_GAMEPADEXTRABARS1 = '/extrabars'
SlashCmdList.GAMEPADEXTRABARS = function(message)
 local db, flyout = ns.db, ns.flyout
 if not db or not flyout then ns.Print('Not ready yet.') return end
 local command, argument = message:match('^%s*(%S*)%s*(.-)%s*$')
 command = (command or ''):lower()
 if command == 'tap' then
  local value = ParseClamped(argument, ns.tapMin, ns.tapMax)
  if value then db.tapWindow = math.floor(value / 10 + .5) * 10; flyout.prepareCombat() end
  ns.Print('Double-tap window: ' .. flyout.tapWindow() .. ' ms')
 elseif command == 'show' then
  local mode = argument:lower()
  if mode == 'held' then db.visibility = 'held'
  elseif mode == 'afteruse' then db.visibility = 'afterUse'
  elseif mode == 'always' then db.visibility = 'always' end
  flyout.refreshAll(true)
  ns.Print('Flyout visibility: ' .. flyout.visibility())
 elseif command == 'combat' then
  if InCombatLockdown() then ns.Print('Leave combat to change this.') return end
  local mode = argument:lower()
  if mode == 'on' or mode == 'off' then db.combatTap = mode == 'on'; flyout.prepareCombat() end
  ns.Print('Combat double-tap: ' .. (db.combatTap ~= false and 'on' or 'off'))
 elseif command == 'opacity' then
  local value = ParseClamped(argument, 0, 1)
  if value then db.opacity = value; flyout.refreshAll(true) end
  ns.Print(('Inactive opacity: %.2f'):format(db.opacity or 1))
 elseif command == 'scale' then
  local value = ParseClamped(argument, .5, 2)
  if value then db.scale = value; flyout.refreshAll(true) end
  ns.Print(('Scale: %.2f'):format(db.scale or 1))
 elseif command == 'reset' then
  db.positions = {}
  flyout.refreshAll(true)
  ns.Print('Positions reset.')
 elseif command == 'status' then
  flyout.status()
 else
  for _, line in ipairs(usage) do ns.Print(line) end
 end
end
