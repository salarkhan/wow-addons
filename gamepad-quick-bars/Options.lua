local ADDON, ns = ...

-- Options.lua: the addon's page in Options > AddOns, built on Blizzard's Settings
-- API (Blizzard_Settings_Shared; see Blizzard_ImplementationReadme.lua there). Each
-- control is a proxy setting over ns.settings, so the page and /quickbars read and
-- write the same saved values and re-apply them the same way (through ns.flyout).
--
-- Changes made in combat are stored right away. The parts that cannot change in
-- combat (the secure double-tap setup) pick them up when combat ends, from the
-- PLAYER_REGEN_ENABLED refresh in Flyout.lua.
--
-- Public API (ns.options): category, the registered Settings category.

local settings, flyout = ns.settings, ns.flyout
local options = {}
ns.options = options

local categoryName = 'Gamepad Quick Bars'
-- Prefix for the Settings variable names, which are global to the Settings system.
local variablePrefix = 'GAMEPAD_QUICK_BARS_'

--- Registers a proxy setting backed by a getter/setter pair.
local function Proxy(category, key, varType, name, default, get, set)
 return Settings.RegisterProxySetting(category, variablePrefix .. key, varType, name, default, get, set)
end

--- A slider with a formatted value label on its right.
local function Slider(category, setting, min, max, step, format, tooltip)
 local sliderOptions = Settings.CreateSliderOptions(min, max, step)
 sliderOptions:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, format)
 return Settings.CreateSlider(category, setting, sliderOptions, tooltip)
end

--- Slider label for a 0-1 or 0.5-2 value shown as a percentage.
local function Percent(value) return ('%d%%'):format(math.floor(value * 100 + .5)) end

--- Rounds to the nearest multiple of `step`, so slider values do not carry float noise.
local function Snap(value, step)
 return math.floor(value / step + .5) * step
end

local function Register()
 local category, layout = Settings.RegisterVerticalLayoutCategory(categoryName)
 options.category = category

 local tap = Proxy(category, 'TAP_WINDOW', Settings.VarType.Number, 'Double-tap speed', ns.tapDefault,
  settings.TapWindow,
  function(value)
   settings.SetTapWindow(math.max(ns.tapMin, math.min(ns.tapMax, value)))
   flyout.prepareCombat()
  end)
 Slider(category, tap, ns.tapMin, ns.tapMax, 10, function(value) return ('%d ms'):format(value) end,
  'How quickly the second tap has to follow the first. Raise it if double taps are missed; lower it if single taps open the bar by accident.')

 local show = Proxy(category, 'VISIBILITY', Settings.VarType.String, 'Show the extra bar', 'held',
  settings.Visibility,
  function(value)
   settings.SetVisibility(value)
   flyout.refreshAll(true)
  end)
 Settings.CreateDropdown(category, show, function()
  local container = Settings.CreateControlTextContainer()
  container:Add('held', 'While held', 'Only while you hold the trigger after a double tap.')
  container:Add('always', 'Always', 'Both extra bars stay on screen. Handy for dragging spells onto them.')
  return container:GetData()
 end, 'When the extra bars are on screen. With the Compact action bar layout they only show while held.')

 local combat = Proxy(category, 'COMBAT_TAP', Settings.VarType.Boolean, 'Double tap in combat', true,
  settings.CombatTap,
  function(value)
   settings.SetCombatTap(value)
   flyout.prepareCombat()
  end)
 Settings.CreateCheckbox(category, combat,
  'Let the double tap open the extra bar during combat. A change made in combat takes effect when combat ends.')

 local opacity = Proxy(category, 'OPACITY', Settings.VarType.Number, 'Idle opacity', 1,
  settings.Opacity,
  function(value)
   settings.SetOpacity(math.max(0, math.min(1, Snap(value, .05))))
   flyout.refreshAll(true)
  end)
 Slider(category, opacity, 0, 1, .05, Percent,
  'How see-through an extra bar is while it is shown but not in use (Always mode).')

 local scale = Proxy(category, 'SCALE', Settings.VarType.Number, 'Size', 1,
  settings.Scale,
  function(value)
   settings.SetScale(math.max(.5, math.min(2, Snap(value, .05))))
   flyout.refreshAll(true)
  end)
 Slider(category, scale, .5, 2, .05, Percent,
  'How big the extra bars are. Not used with the Compact action bar layout, where they match the native bar.')

 layout:AddInitializer(CreateSettingsButtonInitializer('Positions', 'Reset positions', function()
  settings.ResetPositions()
  flyout.refreshAll(true)
  ns.Print('Positions reset.')
 end, 'Move both extra bars back to their default spots. To place them yourself, open Edit Mode and drag them.', true))

 Settings.RegisterAddOnCategory(category)
end

EventUtil.ContinueOnAddOnLoaded(ADDON, Register)
