local _, ns = ...

-- Slash.lua: /quickbars. Each command validates its argument, stores it through
-- ns.settings, asks Flyout.lua (ns.flyout) to re-apply, and echoes the resulting
-- value. With no/unknown command it prints the usage list. Loads last; nothing
-- depends on it.

local settings = ns.settings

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
 '/quickbars tap <100-400>        double-tap window in ms',
 '/quickbars show held|always',
 '/quickbars combat on|off        double-tap detection in combat',
 '/quickbars opacity <0-1>        alpha of a shown-but-inactive flyout',
 '/quickbars scale <0.5-2>',
 '/quickbars reset                default positions',
 '/quickbars status',
}

SLASH_GAMEPADQUICKBARS1 = '/quickbars'
-- The addon was called Gamepad Extra Bars; keep its old command working.
SLASH_GAMEPADQUICKBARS2 = '/extrabars'
SlashCmdList.GAMEPADQUICKBARS = function(message)
 local flyout = ns.flyout
 if not settings.db or not flyout then ns.Print('Not ready yet.') return end
 local command, argument = message:match('^%s*(%S*)%s*(.-)%s*$')
 command = (command or ''):lower()
 if command == 'tap' then
  local value = ParseClamped(argument, ns.tapMin, ns.tapMax)
  if value then settings.SetTapWindow(value); flyout.prepareCombat() end
  ns.Print('Double-tap window: ' .. settings.TapWindow() .. ' ms')
 elseif command == 'show' then
  settings.SetVisibility(argument)
  flyout.refreshAll(true)
  ns.Print('Flyout visibility: ' .. settings.Visibility())
 elseif command == 'combat' then
  if InCombatLockdown() then ns.Print('Leave combat to change this.') return end
  local mode = argument:lower()
  if mode == 'on' or mode == 'off' then settings.SetCombatTap(mode == 'on'); flyout.prepareCombat() end
  ns.Print('Combat double-tap: ' .. (settings.CombatTap() and 'on' or 'off'))
 elseif command == 'opacity' then
  local value = ParseClamped(argument, 0, 1)
  if value then settings.SetOpacity(value); flyout.refreshAll(true) end
  ns.Print(('Inactive opacity: %.2f'):format(settings.Opacity()))
 elseif command == 'scale' then
  local value = ParseClamped(argument, .5, 2)
  if value then settings.SetScale(value); flyout.refreshAll(true) end
  ns.Print(('Scale: %.2f'):format(settings.Scale()))
 elseif command == 'reset' then
  settings.ResetPositions()
  flyout.refreshAll(true)
  ns.Print('Positions reset.')
 elseif command == 'status' then
  flyout.status()
 else
  for _, line in ipairs(usage) do ns.Print(line) end
 end
end
