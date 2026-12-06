local _, ns = ...

-- Slash.lua: /quickbars. WoW looks for SLASH_<KEY>1, SLASH_<KEY>2, ... globals and
-- calls SlashCmdList.<KEY> with the rest of the line; the two <KEY>s must match. Each command validates its argument, stores it through
-- ns.settings, asks Flyout.lua (ns.flyout) to re-apply, and echoes the resulting
-- value. With no/unknown command it prints the usage list. Loads last; nothing
-- depends on it.

local settings = ns.settings

--- Parses slash-command input into a number. Returns nil (so the caller leaves the
--- setting alone) if it is not a number or is NaN. The setters clamp the range.
---@param text string
---@return number|nil
local function ParseNumber(text)
 local value = tonumber(text)
 if value and value == value then return value end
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
SlashCmdList.GAMEPADQUICKBARS = function(message)
 local flyout = ns.flyout
 if not settings.db or not flyout then ns.Print('Not ready yet.') return end
 local command, argument = message:match('^%s*(%S*)%s*(.-)%s*$')
 command = command:lower()
 if command == 'tap' then
  local value = ParseNumber(argument)
  if value then settings.SetTapWindow(value); flyout.prepareCombat() end
  ns.Print('Double-tap window: ' .. settings.TapWindow() .. ' ms')
 elseif command == 'show' then
  settings.SetVisibility(argument)
  flyout.refreshAll(true)
  ns.Print('Flyout visibility: ' .. settings.Visibility())
 elseif command == 'combat' then
  local mode = argument:lower()
  if mode == 'on' or mode == 'off' then settings.SetCombatTap(mode == 'on'); flyout.prepareCombat() end
  -- Like the Options checkbox: stored now; in combat it takes effect when combat ends.
  ns.Print('Combat double-tap: ' .. (settings.CombatTap() and 'on' or 'off'))
 elseif command == 'opacity' then
  local value = ParseNumber(argument)
  if value then settings.SetOpacity(value); flyout.refreshAll(true) end
  ns.Print(('Inactive opacity: %.2f'):format(settings.Opacity()))
 elseif command == 'scale' then
  local value = ParseNumber(argument)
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
