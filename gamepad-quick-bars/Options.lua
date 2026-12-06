local ADDON, ns = ...

-- Options.lua: the addon's page in Options > AddOns.
--
-- Why a canvas page: a vertical-layout category hands Blizzard initializer objects
-- (Settings.CreateSlider and friends) that the Settings panel's search box reads
-- (SettingsPanelMixin:FindInitializersMatchingSearchText). Those objects come from
-- addon code, so reading them taints the rest of the search, and a later protected
-- call (the Social category's IsUserOAuthed) is blocked. A canvas category is just
-- a frame: search skips it (it only walks vertical layouts) and registration runs
-- through SettingsInbound's secure attribute delegate.
--
-- Native look: the page is built from the same Blizzard templates the native rows
-- use and copies their geometry (all in Blizzard_Settings_Shared):
--   header      SettingsListTemplate's Header (Blizzard_SettingsList.xml): title,
--               divider and a Defaults button
--   rows        SettingsListElementTemplate, laid out like SettingsListMixin's
--               scroll view (Blizzard_SettingsList.lua: header -15/-2, padding
--               10 top / 25 left, 9 between rows) with the label anchored like
--               SettingsListElementMixin:Init (Blizzard_SettingControls.lua)
--   controls    MinimalSliderWithSteppersTemplate, SettingsCheckboxTemplate and
--               UIPanelButtonTemplate, placed where Settings*ControlMixin:OnLoad
--               places them
--
-- Things it deliberately does not do:
--   * no Settings setting/initializer objects (proxy settings, CreateSlider, ...);
--   * no prompted binding footers: the native slider and dropdown rows push one onto
--     the gamepad binding stack on select (SettingsSliderControlMixin:OnSmartNavSelect),
--     and changing that stack from addon code taints it;
--   * no StaticPopup: the Defaults button resets this page directly;
--   * no dropdowns: a Blizzard dropdown builds its menu from the addon's options, so
--     opening it shows the menu tainted, and gamepad navigation (FrameControlsManager
--     and SmartNavigation) records it as a popup from tainted code. Closing the panel
--     later reads that state, and the gamepad action bar's
--     SetPreferredGamepadInteractTarget is blocked (seen in a taint log). Two-way
--     choices are checkboxes instead.
--
-- Gamepad: SmartNavigation finds buttons on its own (Utility.FindButtons). The page
-- only tunes it with SmartNavigation_MarkFrameIgnored, which Blizzard allows from
-- addon code out of combat (Blizzard_GamepadSmartNavigation/Utility.lua), so a slider
-- row navigates as [<] [>] and the A button steps. Because of that the controls are
-- only ever built out of combat.
--
-- Values: every control reads and writes ns.settings directly and re-applies through
-- ns.flyout, the same way /quickbars does. Changes take effect at once (there is no
-- Apply step); the parts that cannot change in combat (the secure double-tap setup)
-- pick them up when combat ends, from the PLAYER_REGEN_ENABLED refresh in Flyout.lua.

local settings, flyout = ns.settings, ns.flyout

local categoryName = 'Gamepad Quick Bars'

-- Geometry copied from the native settings list (see the header comment).
local headerHeight = 50
local rowLeft, rowRight = -15 + 25, -20  -- scroll box inset plus the view's left padding
local rowTop = -(headerHeight + 2 + 10)   -- below the header, plus the view's top padding
local rowHeight, rowSpacing = 26, 9
local labelLeft, labelRight = 37, -85     -- label: from the row's left, to the row's center
local controlLeft = -80                    -- slider and checkbox start this far left of center

--- Slider label for a 0-1 or 0.5-2 value shown as a percentage.
local function Percent(value) return ('%d%%'):format(math.floor(value * 100 + .5)) end

--- Rounds to the nearest multiple of `step`, so slider values do not carry float noise.
--- (The settings setters clamp the range.)
local function Snap(value, step)
 return math.floor(value / step + .5) * step
end

-- The page's controls, top to bottom. `default` is what the Defaults button restores;
-- `get` and `set` go through ns.settings (which validates and clamps) and re-apply.
local controls = {
 {
  kind = 'slider', name = 'Double-tap speed',
  tooltip = 'How quickly the second tap has to follow the first. Raise it if double taps are missed; lower it if single taps open the bar by accident.',
  min = ns.tapMin, max = ns.tapMax, step = 10, default = ns.tapDefault,
  format = function(value) return ('%d ms'):format(value) end,
  get = settings.TapWindow,
  set = function(value)
   settings.SetTapWindow(value)
   flyout.prepareCombat()
  end,
 },
 {
  kind = 'checkbox', name = 'Always show the extra bars',
  tooltip = 'Keep both extra bars on screen, not only while you hold the trigger after a double tap. Handy for dragging spells onto them. With the Compact action bar layout they only show while held.',
  default = false,
  get = function() return settings.Visibility() == 'always' end,
  set = function(value)
   settings.SetVisibility(value and 'always' or 'held')
   flyout.refreshAll(true)
  end,
 },
 {
  kind = 'checkbox', name = 'Double tap in combat',
  tooltip = 'Let the double tap open the extra bar during combat. A change made in combat takes effect when combat ends.',
  default = true,
  get = settings.CombatTap,
  set = function(value)
   settings.SetCombatTap(value)
   flyout.prepareCombat()
  end,
 },
 {
  kind = 'slider', name = 'Idle opacity',
  tooltip = 'How see-through an extra bar is while it is shown but not in use (Always mode).',
  min = 0, max = 1, step = .05, default = 1, format = Percent,
  get = settings.Opacity,
  set = function(value)
   settings.SetOpacity(Snap(value, .05))
   flyout.refreshAll(true)
  end,
 },
 {
  kind = 'slider', name = 'Size',
  tooltip = 'How big the extra bars are. Not used with the Compact action bar layout, where they match the native bar.',
  min = .5, max = 2, step = .05, default = 1, format = Percent,
  get = settings.Scale,
  set = function(value)
   settings.SetScale(Snap(value, .05))
   flyout.refreshAll(true)
  end,
 },
 {
  kind = 'button', name = 'Positions', buttonText = 'Reset positions',
  tooltip = 'Move both extra bars back to their default spots. To place them yourself, open Edit Mode and drag them.',
  click = function()
   settings.ResetPositions()
   flyout.refreshAll(true)
   ns.Print('Positions reset.')
  end,
 },
}

-- The canvas frame Blizzard shows in the panel, and whether its controls exist yet.
local page = CreateFrame('Frame', 'GamepadQuickBarsOptions')
page:Hide()
local built = false
-- True while the page copies saved values into its controls, so the controls'
-- change callbacks do not write them straight back.
local syncing = false

--- Adds a control's name and description to `tooltip`, the way Settings.InitTooltip does.
local function FillTooltip(tooltip, spec)
 GameTooltip_AddHighlightLine(tooltip, spec.name)
 GameTooltip_AddNormalLine(tooltip, spec.tooltip)
end

--- Copies the saved values into the controls (page shown, /quickbars changed something,
--- Defaults pressed).
local function Sync()
 if not built then return end
 syncing = true
 for _, spec in ipairs(controls) do
  local widget = spec.widget
  if spec.kind == 'slider' then
   widget:SetValue(spec.get())
  elseif spec.kind == 'checkbox' then
   widget:SetChecked(spec.get())
  end
 end
 syncing = false
end

--- Restores every control's default value and re-applies it.
local function RestoreDefaults()
 for _, spec in ipairs(controls) do
  if spec.default ~= nil then spec.set(spec.default) end
 end
 Sync()
end

--- A row like the native ones: label on the left with the row's tooltip, control on the right.
local function CreateRow(index, spec)
 local row = CreateFrame('Frame', nil, page, 'SettingsListElementTemplate')
 local top = rowTop - (index - 1) * (rowHeight + rowSpacing)
 row:SetHeight(rowHeight)
 row:SetPoint('TOPLEFT', rowLeft, top)
 row:SetPoint('TOPRIGHT', rowRight, top)
 row.Text:SetText(spec.name)
 row.Text:SetPoint('LEFT', labelLeft, 0)
 row.Text:SetPoint('RIGHT', row, 'CENTER', labelRight, 0)
 row:SetTooltipFunc(function() FillTooltip(SettingsTooltip, spec) end)
 -- The label area is for the mouse; on a gamepad the cursor goes to the control.
 SmartNavigation_MarkFrameIgnored(row.Tooltip)
 return row
end

local function CreateSlider(row, spec)
 local slider = CreateFrame('Frame', nil, row, 'MinimalSliderWithSteppersTemplate')
 slider:SetWidth(250)
 slider:SetPoint('LEFT', row, 'CENTER', controlLeft, 3)
 local formatters = {[MinimalSliderWithSteppersMixin.Label.Right] = CreateMinimalSliderFormatter(MinimalSliderWithSteppersMixin.Label.Right, spec.format)}
 slider:Init(spec.get(), spec.min, spec.max, math.floor((spec.max - spec.min) / spec.step + .5), formatters)
 slider:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
  if not syncing then spec.set(value) end
 end)
 -- The thumb cannot be dragged with a gamepad; its [<] and [>] steppers are buttons.
 SmartNavigation_MarkFrameIgnored(slider.Slider)
 return slider
end

local function CreateCheckbox(row, spec)
 local checkbox = CreateFrame('CheckButton', nil, row, 'SettingsCheckboxTemplate')
 checkbox:SetPoint('LEFT', row, 'CENTER', controlLeft, 0)
 checkbox:SetChecked(spec.get())
 checkbox:SetTooltipFunc(function() FillTooltip(SettingsTooltip, spec) end)
 checkbox:SetScript('OnClick', function(button)
  local checked = button:GetChecked() and true or false
  PlaySound(checked and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
  spec.set(checked)
 end)
 -- Clicking the label toggles it too, as on the native rows.
 row.Tooltip:SetScript('OnMouseUp', function()
  if checkbox:IsEnabled() then checkbox:Click() end
 end)
 return checkbox
end

local function CreateButton(row, spec)
 local button = CreateFrame('Button', nil, row, 'UIPanelButtonTemplate')
 button:SetWidth(200)
 button:SetPoint('LEFT', row, 'CENTER', -40, 0)
 button:SetText(spec.buttonText)
 button:SetScript('OnClick', spec.click)
 return button
end

local builders = {slider = CreateSlider, checkbox = CreateCheckbox, button = CreateButton}

--- Builds the header and the rows. Out of combat only (see the header comment).
local function Build()
 built = true
 local title = page:CreateFontString(nil, 'ARTWORK', 'GameFontHighlightHuge')
 title:SetJustifyH('LEFT')
 title:SetPoint('TOPLEFT', 7, -22)
 title:SetText(categoryName)
 local divider = page:CreateTexture(nil, 'ARTWORK')
 divider:SetAtlas('Options_HorizontalDivider', true)
 divider:SetPoint('TOP', 0, -headerHeight)
 local defaults = CreateFrame('Button', nil, page, 'UIPanelButtonTemplate')
 defaults:SetSize(96, 22)
 defaults:SetPoint('TOPRIGHT', -36, -16)
 defaults:SetText(SETTINGS_DEFAULTS)
 defaults:SetScript('OnClick', RestoreDefaults)
 for index, spec in ipairs(controls) do
  spec.widget = builders[spec.kind](CreateRow(index, spec), spec)
 end
end

-- Shown when the page is first opened in combat, until combat ends.
local combatNotice = page:CreateFontString(nil, 'ARTWORK', 'GameFontNormal')
combatNotice:SetPoint('CENTER')
combatNotice:SetText('These options will be available when combat ends.')
combatNotice:Hide()

--- Builds the page if it can, syncs it, and points the gamepad cursor at it: Blizzard
--- unparents a canvas while another category is shown, so the panel's button list
--- has to be refreshed whenever the page comes back.
local function OnShow()
 if not built then
  if InCombatLockdown() then
   combatNotice:Show()
   page:RegisterEvent('PLAYER_REGEN_ENABLED')
   return
  end
  Build()
 end
 Sync()
 if not InCombatLockdown() and SmartNavigation then SmartNavigation:RefreshButtonGroups() end
end

page:SetScript('OnShow', OnShow)
page:SetScript('OnEvent', function(self, event)
 if event ~= 'PLAYER_REGEN_ENABLED' then return end
 self:UnregisterEvent(event)
 combatNotice:Hide()
 if self:IsVisible() then OnShow() end
end)

-- Called by the Settings panel (SettingsPanelMixin: CallRefreshOnCanvases and
-- CallDefaultOnCanvases, each behind a taint barrier): refresh on open, and the
-- "reset all settings" choice of the panel's own Defaults dialog.
page.OnRefresh = Sync
page.OnDefault = RestoreDefaults

local function Register()
 local category = Settings.RegisterCanvasLayoutCategory(page, categoryName)
 Settings.RegisterAddOnCategory(category)
end

EventUtil.ContinueOnAddOnLoaded(ADDON, Register)
