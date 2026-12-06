-- wow.lua: a small, deterministic stand-in for the parts of the WoW client that
-- gamepad-quick-bars touches.
--
-- It exists for characterization testing: the current addon and a refactored
-- copy run against the same client, and their recordings are compared.
--
-- Two layers:
--
--   Blizzard's real Lua (fetched by framexml/fetch.sh, pinned to the Forever
--   1.60.1 client): the whole secure handler implementation from
--   Blizzard_RestrictedAddOnEnvironment. Frame handles, restricted tables and
--   environments, snippet compilation and execution, SecureHandlerWrapScript,
--   SetFrameRef/Execute, the handler templates (built from the real
--   SecureHandlerTemplates.xml) and SecureStateDriverManager all run unmodified.
--
--   This file (the "C side"): everything the client implements natively.
--     * frames, textures, font strings, scripts, events, OnUpdate, visibility,
--       templates, and the frame metatable Blizzard's code copies
--     * security: issecure, securecall, forceinsecure, scrub, and combat
--       lockdown. Protected calls made from tainted code during lockdown are
--       recorded as BLOCKED and not performed
--     * SecureCmdOptionParse (macro conditions)
--     * override bindings, base bindings, key dispatch with emulated modifiers,
--       and the click of a SecureActionButton (a fired action is logged as CAST)
--     * controller state (C_GamePad.GetDeviceMappedState, IsKeyDown)
--     * the native gamepad action bar, GamepadMode, the binding manager,
--       SmartNavigation, Edit Mode, tooltips, cursor and action slots
--     * the Settings panel's canvas categories, and modelled stand-ins for the
--       Blizzard templates the Options page is built from (see "Blizzard
--       templates the Options page is built from" below)
--
-- Assumptions about the C side that could not be checked against source
-- (shared by both versions under test):
--   * taint: each script dispatch from the client starts secure if the handler
--     is Blizzard/client code and tainted if it is addon code; direct Lua calls
--     keep the caller's state
--   * override binding precedence: sticky (test-only) > priority > most recent
--   * a modified key ("CTRL-PAD1") falls back to the plain key if unbound
--   * C_GamePad.ButtonBindingToIndex is 0-based and GetDeviceMappedState's
--     `buttons` array is 1-based
--   * entering/leaving a vehicle, override or possess bar fires
--     UPDATE_BONUS_ACTIONBAR (which wakes the state driver manager)
--   * SecureActionButtonTemplate's OnClick fires its action on key down when
--     `useOnKeyDown` is set, otherwise on key up (Blizzard's SecureTemplates.lua
--     is not loaded)
--   * Slider:SetValue clamps to the range without snapping to the step and fires
--     OnValueChanged only when the value changes; a mouse drag stops on steps
--   * the Settings panel hides a displayed canvas only by hiding itself when it
--     closes (switching categories, which unparents it, is not modelled)

local M = {}

-- HARNESS_HIDE_SNIPPETS=1 prints snippet attributes without their hash, so a
-- comparison shows only behaviour (used by mutation testing).
local hideSnippets = os.getenv('HARNESS_HIDE_SNIPPETS') == '1'

-- Button indices returned by C_GamePad.ButtonBindingToIndex (0-based).
local buttonIndex = {
 PAD1 = 0, PAD2 = 1, PAD3 = 2, PAD4 = 3,
 PADLSHOULDER = 4, PADRSHOULDER = 5, PADLTRIGGER = 6, PADRTRIGGER = 7,
 PADDUP = 8, PADDDOWN = 9, PADDLEFT = 10, PADDRIGHT = 11,
 PADPADDLE1 = 12, PADPADDLE2 = 13,
}
local buttonCount = 14

-- Emulated keyboard modifiers in canonical binding-prefix order.
local modifierCVars = {
 {'ALT', 'GamePadEmulateAlt'},
 {'CTRL', 'GamePadEmulateCtrl'},
 {'SHIFT', 'GamePadEmulateShift'},
}

-- Blizzard files loaded from the FrameXML cache, in their .toc order.
local blizzardDir = 'Blizzard_RestrictedAddOnEnvironment'
local blizzardFiles = {
 'RestrictedInfrastructure.lua',
 'RestrictedEnvironment.lua',
 'RestrictedExecution.lua',
 'RestrictedFrames.lua',
 'SecureHandlers.lua',
 'SecureStateDriver.lua',
}
local blizzardTemplates = 'SecureHandlerTemplates.xml'

-- Parameter lists for inline XML script bodies.
local scriptParams = {
 OnLoad = 'self', OnShow = 'self', OnHide = 'self', OnReceiveDrag = 'self',
 OnClick = 'self, button, down', OnDoubleClick = 'self, button',
 OnAttributeChanged = 'self, name, value', OnEnter = 'self, motion', OnLeave = 'self, motion',
 OnDragStart = 'self, button', OnMouseUp = 'self, button', OnMouseDown = 'self, button',
 OnMouseWheel = 'self, delta',
}

-- Script types every frame supports, plus the extra ones buttons support.
local frameScripts = {
 OnLoad = true, OnShow = true, OnHide = true, OnEvent = true, OnUpdate = true,
 OnAttributeChanged = true, OnEnter = true, OnLeave = true, OnDragStart = true,
 OnDragStop = true, OnReceiveDrag = true, OnMouseDown = true, OnMouseUp = true,
 OnMouseWheel = true, OnSizeChanged = true,
}
local buttonScripts = {OnClick = true, PreClick = true, PostClick = true, OnDoubleClick = true}

local function Pack(...) return {n = select('#', ...), ...} end

local function Hash(text)
 local h = 5381
 for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
 return ('%08x'):format(h)
end

local function Number(v)
 if v == math.floor(v) then return ('%d'):format(v) end
 return (('%.3f'):format(v):gsub('0+$', ''))
end

local function Format(v)
 local t = type(v)
 if t == 'number' then return Number(v) end
 if t == 'string' then
  if #v > 48 or v:find('\n') then
   if hideSnippets then return '<snippet>' end
   return ('<snippet %d bytes #%s>'):format(#v, Hash(v))
  end
  return ('%q'):format(v)
 end
 if t == 'table' then
  if type(v.HarnessLabel) == 'function' then return v:HarnessLabel() end
  return '<table>'
 end
 return tostring(v)
end

local function SortedKeys(t)
 local keys = {}
 for k in pairs(t) do keys[#keys + 1] = k end
 table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
 return keys
end

-- pairs() over sorted keys (numbers before strings, then by value).
local function SortedPairs(t)
 local keys = {}
 for k in next, t do keys[#keys + 1] = k end
 table.sort(keys, function(a, b)
  local ta, tb = type(a), type(b)
  if ta ~= tb then return ta < tb end
  if ta == 'number' or ta == 'string' then return a < b end
  return tostring(a) < tostring(b)
 end)
 local i = 0
 return function()
  i = i + 1
  local k = keys[i]
  if k ~= nil then return k, t[k] end
 end, t, nil
end

local function Serialize(value, indent, out)
 indent = indent or ''
 for _, k in ipairs(SortedKeys(value)) do
  local v = value[k]
  if type(v) == 'table' and type(v.HarnessLabel) ~= 'function' then
   out[#out + 1] = indent .. tostring(k) .. ':'
   Serialize(v, indent .. '  ', out)
  else
   out[#out + 1] = indent .. tostring(k) .. ' = ' .. Format(v)
  end
 end
 return out
end

local function FormatPoints(points)
 local parts = {}
 for _, name in ipairs(SortedKeys(points)) do
  local p = points[name]
  local rel = p.rel and p.rel:HarnessLabel() or 'parent'
  parts[#parts + 1] = ('%s>%s:%s(%s,%s)'):format(name, rel, p.relPoint, Number(p.x), Number(p.y))
 end
 return table.concat(parts, ' ')
end

local function DeepCopy(value)
 if type(value) ~= 'table' then return value end
 local copy = {}
 for k, v in next, value do copy[k] = DeepCopy(v) end
 return copy
end

-------------------------------------------------------------------------------
-- Regions: textures, mask textures, font strings
-------------------------------------------------------------------------------

local Region = {}
Region.__index = Region

local function NewRegion(world, kind, parent, layer, template)
 local region = setmetatable({
  world = world, kind = kind, parent = parent, layer = layer, template = template,
  shown = true, alpha = 1, points = {}, masks = 0,
 }, Region)
 parent.regions[#parent.regions + 1] = region
 return region
end

function Region:HarnessLabel() return '<' .. self.kind .. '>' end
function Region:GetName() return nil end
function Region:GetParent() return self.parent end
function Region:IsForbidden() return false end
function Region:SetAtlas(atlas, useAtlasSize) self.atlas, self.useAtlasSize = atlas, useAtlasSize end
function Region:GetAtlas() return self.atlas end
function Region:SetTexture(texture) self.texture = texture end
function Region:GetTexture() return self.texture end
function Region:SetSize(w, h) self.width, self.height = w, h end
function Region:SetWidth(w) self.width = w end
function Region:SetHeight(h) self.height = h end
function Region:SetAlpha(a) self.alpha = a end
function Region:GetAlpha() return self.alpha end
function Region:Show() self.shown = true end
function Region:Hide() self.shown = false end
function Region:SetShown(v) self.shown = v and true or false end
function Region:IsShown() return self.shown end
function Region:IsVisible() return self.shown and self.parent:IsVisible() end
function Region:AddMaskTexture() self.masks = self.masks + 1 end
function Region:SetText(text) self.text = text end
function Region:GetText() return self.text end
function Region:SetMaxLines(n) self.maxLines = n end
function Region:SetJustifyH(justify) self.justifyH = justify end
function Region:ClearAllPoints() self.points = {} end
function Region:SetAllPoints(rel) self.points = {ALL = {rel = rel, relPoint = 'ALL', x = 0, y = 0}} end
function Region:SetPoint(point, a, b, c, d)
 local rel, relPoint, x, y
 if type(a) == 'table' then rel, relPoint, x, y = a, b or point, c or 0, d or 0
 else x, y = a or 0, b or 0 end
 self.points[point] = {rel = rel, relPoint = relPoint or point, x = x, y = y}
end

-------------------------------------------------------------------------------
-- Frames
--
-- Blizzard's handle code builds "surrogate" copies of frames
-- ({[0] = frame[0], [1] = frame}, same metatable) and calls frame methods on
-- them, so every method first resolves a surrogate to its frame.
-------------------------------------------------------------------------------

local Frame = {}
local FrameMethods = {}
local FrameMT = {__index = FrameMethods}

function Frame:HarnessLabel() return self.name or self.anonLabel end
function Frame:GetName() return self.name end
function Frame:GetParent() return self.parent end
function Frame:GetObjectType() return self.kind end
function Frame:IsObjectType(kind) return self.kind == kind or kind == 'Frame' end
function Frame:IsForbidden() return false end
function Frame:HasAccessConstraints() return false end
function Frame:HasAnyForbiddenAspects() return false end
function Frame:SetForbidden() end
--- Returns (isProtected, isExplicitlyProtected); secure templates are explicit.
function Frame:IsProtected() return self.protected, self.protected end
function Frame:HasScript(script)
 return frameScripts[script] == true or (self.kind == 'Button' and buttonScripts[script] == true)
end

-- False (and records BLOCKED) when tainted code touches a protected frame in combat.
function Frame:Allowed(what)
 local world = self.world
 if world.lockdown and not world.secure and self.protected then
  world:Log('BLOCKED %s on %s', what, self:HarnessLabel())
  return false
 end
 return true
end

function Frame:IsShown() return self.shown end
function Frame:IsVisible()
 if not self.shown then return false end
 if self.parent then return self.parent:IsVisible() end
 return true
end

-- Fires OnShow/OnHide on a frame whose visibility just changed, then on its shown descendants.
local function PropagateVisibility(frame, script)
 frame:Fire(script)
 for _, child in ipairs(frame.children) do
  if child.shown then PropagateVisibility(child, script) end
 end
end

function Frame:Show()
 if self.shown or not self:Allowed('Show') then return end
 self.shown = true
 if self.name and not self.native then self.world:Log('show %s', self.name) end
 if self:IsVisible() then PropagateVisibility(self, 'OnShow') end
end

function Frame:Hide()
 if not self.shown or not self:Allowed('Hide') then return end
 local wasVisible = self:IsVisible()
 self.shown = false
 if self.name and not self.native then self.world:Log('hide %s', self.name) end
 if wasVisible then PropagateVisibility(self, 'OnHide') end
end

function Frame:SetShown(v) if v then self:Show() else self:Hide() end end

function Frame:SetSize(w, h) if self:Allowed('SetSize') then self.width, self.height = w, h end end
function Frame:SetWidth(w) if self:Allowed('SetWidth') then self.width = w end end
function Frame:SetHeight(h) if self:Allowed('SetHeight') then self.height = h end end
function Frame:GetWidth() return self.width end
function Frame:GetHeight() return self.height end
function Frame:SetAlpha(a) self.alpha = a end
function Frame:GetAlpha() return self.alpha end
function Frame:SetScale(s) if self:Allowed('SetScale') then self.scale = s end end
function Frame:GetScale() return self.scale end
function Frame:GetEffectiveScale()
 local parent = self.parent
 return self.scale * (parent and parent:GetEffectiveScale() or 1)
end
function Frame:EnableMouse(v) if self:Allowed('EnableMouse') then self.mouse = v and true or false end end
function Frame:IsMouseEnabled() return self.mouse end
function Frame:SetMovable(v) self.movable = v and true or false end
function Frame:SetClampedToScreen(v) self.clamped = v and true or false end
function Frame:RegisterForDrag(...) self.drag = table.concat({...}, ',') end
function Frame:SetFrameLevel(level) self.level = level end
function Frame:GetFrameLevel() return self.level end
function Frame:SetFrameStrata(strata) self.strata = strata end
function Frame:GetFrameStrata() return self.strata end
function Frame:StartMoving() if self.movable then self.moving = true end end
function Frame:StopMovingOrSizing() self.moving = false end

function Frame:RegisterForClicks(...)
 if not self:Allowed('RegisterForClicks') then return end
 self.clicks = {}
 for _, kind in ipairs({...}) do self.clicks[kind] = true end
end

function Frame:ClearAllPoints() if self:Allowed('ClearAllPoints') then self.points = {} end end
function Frame:SetAllPoints(rel)
 if self:Allowed('SetAllPoints') then self.points = {ALL = {rel = rel, relPoint = 'ALL', x = 0, y = 0}} end
end
function Frame:SetPoint(point, a, b, c, d)
 if not self:Allowed('SetPoint') then return end
 Region.SetPoint(self, point, a, b, c, d)
end

-- Only CENTER-on-UIParent:BOTTOMLEFT anchoring is supported, which is all the addon uses.
function Frame:GetCenter()
 local p = self.points.CENTER
 if p and p.rel == self.world.env.UIParent and p.relPoint == 'BOTTOMLEFT' then return p.x, p.y end
end

function Frame:CreateTexture(_, layer, template) return NewRegion(self.world, 'Texture', self, layer, template) end
function Frame:CreateMaskTexture() return NewRegion(self.world, 'MaskTexture', self) end
function Frame:CreateFontString(_, layer, template) return NewRegion(self.world, 'FontString', self, layer, template) end

function Frame:SetScript(script, fn) self.scripts[script] = fn end
function Frame:GetScript(script) return self.scripts[script] end
function Frame:HookScript(script, fn)
 self.hooks[script] = self.hooks[script] or {}
 table.insert(self.hooks[script], fn)
end

-- The client dispatching a script: the handler, then its hooks. Each call
-- starts with the security of the function being called (see World:Dispatch).
function Frame:Fire(script, ...)
 local handler = self.scripts[script]
 if handler then self.world:Dispatch(handler, self, ...) end
 for _, hook in ipairs(self.hooks[script] or {}) do self.world:Dispatch(hook, self, ...) end
end

function Frame:RegisterEvent(event) self.events[event] = true end
function Frame:UnregisterEvent(event) self.events[event] = nil end
function Frame:UnregisterAllEvents() self.events = {} end
function Frame:IsEventRegistered(event) return self.events[event] == true end

function Frame:SetAttribute(name, value)
 if not self:Allowed('SetAttribute ' .. tostring(name)) then return end
 self.attributes[name] = value
 self:Fire('OnAttributeChanged', name, value)
end
function Frame:GetAttribute(name) return self.attributes[name] end

-- Cooldown frames.
function Frame:SetSwipeTexture(texture) self.swipe = texture end
function Frame:SetCooldownFromDurationObject(duration) self.cooldownValue = duration end
function Frame:Clear() self.cooldownValue = nil end

-- NineSliceCodeTemplate frames (NineSlicePanelMixin:SetBlendMode).
function Frame:SetBlendMode(mode) self.blendMode = mode end

-- Reparenting fires OnShow/OnHide when it changes whether the frame is visible
-- (the Settings panel parents a canvas page to itself while it is displayed).
function Frame:SetParent(parent)
 local wasVisible = self:IsVisible()
 if self.parent then
  for i, child in ipairs(self.parent.children) do
   if child == self then table.remove(self.parent.children, i) break end
  end
 end
 self.parent = parent
 if parent then table.insert(parent.children, self) end
 local visible = self:IsVisible()
 if visible ~= wasVisible then PropagateVisibility(self, visible and 'OnShow' or 'OnHide') end
end

-- Buttons and check buttons.
function Frame:IsEnabled() return self.enabled ~= false end
function Frame:SetEnabled(v) self.enabled = v and true or false end
function Frame:Enable() self.enabled = true end
function Frame:Disable() self.enabled = false end
function Frame:SetChecked(v) self.checked = v and true or false end
function Frame:GetChecked() return self.checked == true end
--- Button:Click(): nothing if disabled; a check button toggles before its OnClick runs.
function Frame:Click(button)
 if not self:IsEnabled() then return end
 if self.kind == 'CheckButton' then self.checked = not self.checked end
 self:Fire('OnClick', button or 'LeftButton', false)
end

for name, fn in pairs(Frame) do
 FrameMethods[name] = function(self, ...)
  local inner = rawget(self, 1)
  if inner ~= nil then self = inner end
  return fn(self, ...)
 end
end

local function IsFrame(value)
 return type(value) == 'table' and getmetatable(value) == FrameMT
end

-------------------------------------------------------------------------------
-- Blizzard templates the Options page is built from. Each builder creates the
-- parentKey children and the mixin methods the page uses, following the real
-- XML and Lua (wow-ui-source@forever 1.60.1):
--   SettingsListElementTemplate,  Blizzard_Settings_Shared/Blizzard_SettingControls.xml
--   SettingsCheckboxTemplate      and .lua (DefaultTooltipMixin, SettingsCheckboxMixin)
--   MinimalSliderWithSteppersTemplate  Blizzard_SharedXML/Shared/Slider/MinimalSlider.xml/.lua
--   UIPanelButtonTemplate         Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.xml
-- Children that only decorate (NewFeature labels, stepper textures, the slider's
-- track and thumb art) are left out.
--
-- Dropdowns (SettingsDropdownWithButtonsTemplate) are deliberately not modelled:
-- opening one shows a Blizzard menu built from addon data, which taints gamepad
-- navigation's state (see Options.lua), so using one fails with "template not
-- modelled".
--
-- Template code runs at the security of whoever created the frame, as XML OnLoad
-- does; a function it calls back into is a separate call, so addon callbacks run
-- as addon code (World:Dispatch).
-------------------------------------------------------------------------------

-- CallbackRegistryMixin: callbacks run as func(owner, ...); a callback registered
-- without an owner gets a made-up one.
local function AddCallbackRegistry(world, frame)
 frame.callbacks = {}
 function frame:RegisterCallback(event, func, owner)
  local list = self.callbacks[event] or {}
  self.callbacks[event] = list
  list[#list + 1] = {func = func, owner = owner or #list + 1}
 end
 function frame:TriggerEvent(event, ...)
  for _, callback in ipairs(self.callbacks[event] or {}) do world:Dispatch(callback.func, callback.owner, ...) end
 end
end

-- DefaultTooltipMixin (SettingsListElementTemplate's Tooltip, SettingsCheckboxTemplate).
local function SetTooltipFunc(self, func) self.tooltipFunc = func end
local function DefaultTooltipOnEnter(self)
 local world = self.world
 local tooltip = world.env.SettingsTooltip
 tooltip:SetOwner(self)
 if self.tooltipFunc then world:Dispatch(self.tooltipFunc) end
 tooltip:Show()
 if self.HoverBackground then self.HoverBackground:Show() end
end
local function DefaultTooltipOnLeave(self)
 self.world.env.SettingsTooltip:Hide()
 if self.HoverBackground then self.HoverBackground:Hide() end
end

local function BuildListElement(world, frame)
 frame.Text = frame:CreateFontString(nil, 'OVERLAY', 'GameFontNormal')
 frame.Text:SetJustifyH('LEFT')
 local tooltip = world:CreateFrame('Frame', nil, frame)
 tooltip:SetPoint('TOPLEFT')
 tooltip:SetPoint('BOTTOMRIGHT', frame, 'BOTTOM', -80, 0)
 tooltip.HoverBackground = tooltip:CreateTexture(nil, 'BACKGROUND')
 tooltip.HoverBackground:Hide()
 tooltip.SetTooltipFunc = SetTooltipFunc
 tooltip:SetScript('OnEnter', DefaultTooltipOnEnter)
 tooltip:SetScript('OnLeave', DefaultTooltipOnLeave)
 frame.Tooltip = tooltip
 function frame:SetTooltipFunc(func) SetTooltipFunc(self.Tooltip, func) end
end

local function BuildCheckbox(world, frame)
 frame.checked = false
 frame.HoverBackground = frame:CreateTexture(nil, 'BACKGROUND')
 frame.HoverBackground:Hide()
 frame.SetTooltipFunc = SetTooltipFunc
 frame:SetScript('OnEnter', DefaultTooltipOnEnter)
 frame:SetScript('OnLeave', DefaultTooltipOnLeave)
end

-- MinimalSliderWithSteppersMixin; the Slider child is a client Slider widget,
-- which clamps to its range and fires OnValueChanged only when the value changes.
local function BuildSlider(world, frame)
 AddCallbackRegistry(world, frame)
 local slider = world:CreateFrame('Slider', nil, frame)
 slider.min, slider.max, slider.step = 0, 0, 0
 function slider:SetMinMaxValues(min, max) self.min, self.max = min, max end
 function slider:GetMinMaxValues() return self.min, self.max end
 function slider:SetValueStep(step) self.step = step end
 function slider:GetValueStep() return self.step end
 function slider:GetValue() return self.value end
 function slider:SetValue(value, userInput)
  value = math.max(self.min, math.min(self.max, value))
  if value == self.value then return end
  self.value = value
  self:Fire('OnValueChanged', value, userInput or false)
 end
 frame.Slider = slider
 frame.Back = world:CreateFrame('Button', nil, frame)
 frame.Forward = world:CreateFrame('Button', nil, frame)
 frame.LeftText = frame:CreateFontString(nil, 'OVERLAY', 'GameFontNormal')
 frame.RightText = frame:CreateFontString(nil, 'OVERLAY', 'GameFontNormal')
 frame.Labels = {frame.LeftText, frame.RightText}
 for _, label in ipairs(frame.Labels) do label:Hide() end

 local function OnStepperClicked(forward)
  local step = slider:GetValueStep()
  slider:SetValue(slider:GetValue() + (forward and step or -step))
 end
 frame.Back:SetScript('OnClick', function() OnStepperClicked(false) end)
 frame.Forward:SetScript('OnClick', function() OnStepperClicked(true) end)

 function frame:FormatValue(value)
  if not self.formatters then return end
  for labelID, formatter in pairs(self.formatters) do
   local label = self.Labels[labelID]
   if label then
    label:SetText(formatter(value))
    label:Show()
   end
  end
 end
 -- SetStepperButtonEnabled: a disabled stepper is also faded to half alpha.
 function frame:UpdateStepperStates()
  local value, min, max = slider:GetValue(), slider:GetMinMaxValues()
  for button, enabled in pairs({[self.Back] = value > min, [self.Forward] = value < max}) do
   button:SetEnabled(enabled)
   button:SetAlpha(enabled and 1 or .5)
  end
 end
 function frame:Init(value, min, max, steps, formatters)
  slider:SetMinMaxValues(min, max)
  slider:SetValueStep((max - min) / steps)
  slider:SetValue(value)
  self.formatters = formatters
  self:FormatValue(value)
  self:UpdateStepperStates()
  slider:SetScript('OnValueChanged', function(_, newValue)
   self:FormatValue(newValue)
   self:UpdateStepperStates()
   self:TriggerEvent('OnValueChanged', newValue)
  end)
 end
 function frame:SetValue(value) slider:SetValue(value) end
end

local function BuildPanelButton(world, frame)
 frame.Text = frame:CreateFontString(nil, 'ARTWORK', 'GameFontNormal')
 function frame:SetText(text) self.Text:SetText(text) end
 function frame:GetText() return self.Text:GetText() end
end

--- A tooltip that records its lines and logs them when shown.
local function AddTooltipLines(world, tooltip, name)
 tooltip.lines = {}
 function tooltip:AddLine(text) table.insert(self.lines, text) end
 local setOwner = tooltip.SetOwner
 function tooltip:SetOwner(owner, ...)
  self.lines = {}
  if setOwner then return setOwner(self, owner, ...) end
  self.owner = owner
 end
 function tooltip:Show() world:Log('%s shows: %s', name, table.concat(self.lines, ' / ')) end
end

-------------------------------------------------------------------------------
-- World
-------------------------------------------------------------------------------

local World = {}
World.__index = World

function World:Log(fmt, ...)
 local line = select('#', ...) > 0 and fmt:format(...) or fmt
 self.output[#self.output + 1] = ('[%5d] %s'):format(self.nowMs, line)
end

function World:Expect(condition, message)
 if condition then
  self:Log('ok: %s', message)
 else
  self.failures = self.failures + 1
  self:Log('EXPECT FAILED: %s', message)
 end
end

local function ErrorText(err) return tostring(err) end

--- True if fn is addon code (tainted); Blizzard and client code are secure.
function World:IsAddonFunction(fn)
 local cached = self.origins[fn]
 if cached == nil then
  local source = debug.getinfo(fn, 'S').source
  cached = self.addonPrefix ~= nil and source:sub(1, #self.addonPrefix) == self.addonPrefix
  self.origins[fn] = cached
 end
 return cached
end

--- Calls fn with an explicit security state; errors are recorded, not raised,
--- as the client does. Restores the previous state afterwards.
function World:Call(secure, fn, ...)
 local saved = self.secure
 self.secure = secure
 local args = Pack(...)
 local ok, err = xpcall(function() return fn(unpack(args, 1, args.n)) end, ErrorText)
 self.secure = saved
 if not ok then self:Log('ERROR %s', err) end
end

--- The client calling a Lua function (script handler, event, OnUpdate):
--- execution starts secure unless the function is addon code.
function World:Dispatch(fn, ...)
 self:Call(not self:IsAddonFunction(fn), fn, ...)
end

--- Runs fn at the current security state, recording (not raising) any error.
function World:Protect(fn)
 self:Call(self.secure, fn)
end

--- Applies a (possibly comma-separated, possibly inherited) template.
function World:ApplyTemplate(frame, name)
 for part in name:gmatch('[^,%s]+') do
  local template = self.templates[part]
  if not template then error('template not modelled: ' .. part) end
  if template.inherits then self:ApplyTemplate(frame, template.inherits) end
  if template.protected then frame.protected = true end
  if template.width then frame.width, frame.height = template.width, template.height end
  for script, fn in pairs(template.scripts) do
   if type(fn) == 'string' then fn = self.env[fn] end
   frame.scripts[script] = fn
  end
  if template.build then template.build(self, frame) end
 end
end

function World:CreateFrame(kind, name, parent, template)
 self.nextId = self.nextId + 1
 local frame = setmetatable({
  [0] = newproxy(),
  world = self, id = self.nextId, kind = kind, name = name, parent = parent,
  template = template or '', shown = true, alpha = 1, scale = 1, width = 0, height = 0,
  level = parent and (parent.level + 1) or 1, strata = parent and parent.strata or 'MEDIUM', mouse = false, points = {}, protected = false,
  attributes = {}, scripts = {}, hooks = {}, events = {},
  children = {}, regions = {}, clicks = {LeftButtonUp = true},
  native = self.creatingNative,
 }, FrameMT)
 if parent then table.insert(parent.children, frame) end
 table.insert(self.frames, frame)
 -- Anonymous frames are labelled by position (parent + child index, or order of
 -- creation for top-level ones), never by a global id, so labels stay stable.
 if not name then
  if parent then
   frame.anonLabel = ('<%s child %d %s>'):format(parent:HarnessLabel(), #parent.children, kind)
  else
   self.anonTop = (self.anonTop or 0) + (frame.native and 0 or 1)
   frame.anonLabel = ('<anon top-level %s %d>'):format(kind, self.anonTop)
  end
 end
 if name then self.env[name] = frame end
 if template then self:ApplyTemplate(frame, template) end
 if frame.protected and self.lockdown and not self.secure then
  self:Log('WARNING protected frame %s created during lockdown', frame:HarnessLabel())
 end
 if frame.scripts.OnLoad then frame:Fire('OnLoad') end
 return frame
end

function World:NativeFrame(kind, name, parent, template)
 local saved = self.creatingNative
 self.creatingNative = true
 local frame = self:CreateFrame(kind, name, parent, template)
 self.creatingNative = saved
 return frame
end

-------------------------------------------------------------------------------
-- Bindings and input
-------------------------------------------------------------------------------

function World:SetOverride(owner, priority, key, action, sticky)
 for i = #self.overrides, 1, -1 do
  local o = self.overrides[i]
  if o.owner == owner and o.key == key then table.remove(self.overrides, i) end
 end
 self.seq = self.seq + 1
 table.insert(self.overrides, {owner = owner, priority = priority and true or false, key = key, action = action, seq = self.seq, sticky = sticky or false})
 self:Log('bind %s %s -> %s%s', owner:HarnessLabel(), key, action, priority and ' (priority)' or '')
end

function World:ClearOverrides(owner)
 local removed = 0
 for i = #self.overrides, 1, -1 do
  if self.overrides[i].owner == owner then table.remove(self.overrides, i); removed = removed + 1 end
 end
 if removed > 0 then self:Log('clear bindings of %s (%d)', owner:HarnessLabel(), removed) end
end

local function Better(a, b)
 if a.sticky ~= b.sticky then return a.sticky end
 if a.priority ~= b.priority then return a.priority end
 return a.seq > b.seq
end

--- The action a key currently resolves to (override first, then base binding).
function World:Resolve(key)
 local best
 for _, o in ipairs(self.overrides) do
  if o.key == key and (not best or Better(o, best)) then best = o end
 end
 if best then return best.action, best end
 return self.bindings[key]
end

--- Base binding (what the Key Bindings UI would set). Fires UPDATE_BINDINGS.
function World:Bind(key, action)
 self.bindings[key] = action
 self:Log('base binding %s -> %s', key, tostring(action))
 self:FireEvent('UPDATE_BINDINGS')
end

--- A test-only override that beats every other binding (simulates a conflict).
function World:StickyOverride(key, action)
 self.stickyOwner = self.stickyOwner or self:NativeFrame('Frame', 'OtherAddonBindingOwner')
 self:SetOverride(self.stickyOwner, true, key, action, true)
end

function World:ModifierHeld(name)
 for _, entry in ipairs(modifierCVars) do
  if entry[1] == name then
   local key = self.cvars[entry[2]]
   return key ~= nil and self.keys[key] == true
  end
 end
 return false
end

function World:IsModifierKey(key)
 for _, entry in ipairs(modifierCVars) do
  if self.cvars[entry[2]] == key then return true end
 end
 return false
end

function World:ModifierPrefix()
 local prefix = ''
 for _, entry in ipairs(modifierCVars) do
  if self:ModifierHeld(entry[1]) then prefix = prefix .. entry[1] .. '-' end
 end
 return prefix
end

function World:DispatchBinding(action, down)
 local name, button = (action or ''):match('^CLICK (.+):(.+)$')
 if not name then return end
 local frame = self.env[name]
 if IsFrame(frame) then self:Click(frame, button, down) end
end

function World:Press(key)
 if self.keys[key] then return end
 self.keys[key] = true
 if self:IsModifierKey(key) then
  self:Log('press %s (emulated modifier)', key)
  self:FireEvent('MODIFIER_STATE_CHANGED')
  return
 end
 local prefix = self:ModifierPrefix()
 local action = self:Resolve(prefix .. key)
 if not action and prefix ~= '' then action = self:Resolve(key) end
 self.pressed[key] = action
 self:Log('press %s%s -> %s', prefix, key, action or 'none')
 self:DispatchBinding(action, true)
end

function World:Release(key)
 if not self.keys[key] then return end
 self.keys[key] = nil
 local action = self.pressed[key]
 self.pressed[key] = nil
 self:Log('release %s', key)
 if self:IsModifierKey(key) then self:FireEvent('MODIFIER_STATE_CHANGED') end
 self:DispatchBinding(action, false)
end

--- A binding click: the client runs the button's OnClick (wrapped or not).
function World:Click(frame, button, down)
 local kind = down and 'Down' or 'Up'
 if not (frame.clicks['Any' .. kind] or frame.clicks[button .. kind]) then return end
 frame:Fire('OnClick', button, down)
end

-- SecureActionButtonTemplate's OnClick (client-side emulation, see header).
local function SecureActionButtonOnClick(self, _, down)
 local onDown = self:GetAttribute('useOnKeyDown') and true or false
 if onDown ~= (down and true or false) then return end
 if self:GetAttribute('type') == 'action' then
  self.world:Log('CAST action slot %s via %s', Format(self:GetAttribute('action')), self:HarnessLabel())
 end
end

-------------------------------------------------------------------------------
-- Macro conditions (SecureCmdOptionParse)
-------------------------------------------------------------------------------

function World:EvaluateCondition(token)
 token = token:match('^%s*(.-)%s*$')
 if token == '' or token:find('^@') then return true end
 local negate = false
 if token:find('^no') and token ~= 'nocombat' then negate = true; token = token:sub(3)
 elseif token == 'nocombat' then negate = true; token = 'combat' end
 local name, arg = token:match('^([^:]+):?(.*)$')
 local result
 if name == 'combat' then result = self.combat
 elseif name == 'mod' then
  if arg == '' then
   result = self:ModifierPrefix() ~= ''
  else
   result = false
   for mod in arg:gmatch('[^/]+') do
    if self:ModifierHeld(mod:upper()) then result = true end
   end
  end
 elseif self.conditions[name] ~= nil then result = self.conditions[name]
 else error('macro condition not modelled: ' .. token) end
 if negate then return not result end
 return result
end

--- Returns the value of the first clause whose conditions hold, or nil.
function World:EvaluateMacro(macro)
 for clause in (macro .. ';'):gmatch('([^;]*);') do
  local rest = clause:match('^%s*(.-)%s*$')
  local groups = {}
  while rest:sub(1, 1) == '[' do
   local group, after = rest:match('^%[([^%]]*)%]%s*(.*)$')
   groups[#groups + 1] = group
   rest = after
  end
  local matched = #groups == 0
  for _, group in ipairs(groups) do
   local all = true
   for token in (group .. ','):gmatch('([^,]*),') do
    if not self:EvaluateCondition(token) then all = false end
   end
   if all then matched = true end
  end
  if matched then return rest end
 end
end

-------------------------------------------------------------------------------
-- Time and simulation helpers
-------------------------------------------------------------------------------

local stepMs = 5

function World:Step()
 self.nowMs = self.nowMs + stepMs
 for _, frame in ipairs(self.frames) do
  if frame.scripts.OnUpdate and frame:IsVisible() then frame:Fire('OnUpdate', stepMs / 1000) end
 end
end

function World:Advance(ms)
 for _ = 1, math.ceil(ms / stepMs) do self:Step() end
end

function World:FireEvent(event, ...)
 local args = Pack(...)
 local shown = {}
 for i = 1, args.n do shown[i] = Format(args[i]) end
 self:Log('event %s%s', event, args.n > 0 and (' ' .. table.concat(shown, ' ')) or '')
 for _, frame in ipairs(self.frames) do
  if frame.events[event] then frame:Fire('OnEvent', event, unpack(args, 1, args.n)) end
 end
end

function World:EnterCombat()
 self.combat = true
 self:FireEvent('PLAYER_REGEN_DISABLED')
 self.lockdown = true
 self:Log('-- lockdown on')
end

--- Edge case: lockdown starts and the state drivers update before the addon
--- sees PLAYER_REGEN_DISABLED.
function World:EnterCombatDriverFirst()
 self.combat = true
 self.lockdown = true
 self:Log('-- lockdown on (drivers update before the event)')
 self.env.SecureStateDriverManager:Fire('OnUpdate', 60)
 self:FireEvent('PLAYER_REGEN_DISABLED')
end

function World:LeaveCombat()
 self.combat = false
 self.lockdown = false
 self:Log('-- lockdown off')
 self:FireEvent('PLAYER_REGEN_ENABLED')
end

-- Macro conditions whose changes come with an event the state driver manager
-- listens for (assumption: entering/leaving a vehicle, override or possess bar
-- updates the bonus action bar). Other changes (e.g. death) are only seen on
-- the manager's next throttled tick.
local conditionEvents = {vehicleui = 'UPDATE_BONUS_ACTIONBAR', overridebar = 'UPDATE_BONUS_ACTIONBAR', possessbar = 'UPDATE_BONUS_ACTIONBAR'}

--- Changes a macro condition.
function World:SetCondition(name, value)
 self.conditions[name] = value
 self:Log('condition %s = %s', name, tostring(value))
 if conditionEvents[name] then self:FireEvent(conditionEvents[name]) end
end

function World:SetCVar(name, value)
 self.cvars[name] = value
 self:FireEvent('CVAR_UPDATE', name, value)
end

function World:Slash(text)
 self:Log('slash /quickbars %s', text)
 self:Dispatch(self.env.SlashCmdList.GAMEPADQUICKBARS, text)
end

--- The Settings panel opening on the addon's category, as SettingsPanelMixin:
--- DisplayLayout does for a canvas: the page is parented to the panel's canvas and
--- shown, then its OnRefresh runs (securecallfunction(CallRefreshOnFrame, frame)).
function World:OpenOptions()
 self:Log('open options page')
 local category = self.optionsCategory
 if not category then self:Log('no options page is registered') return end
 local env, frame = self.env, category.frame
 local canvas = env.SettingsPanel.Container.SettingsCanvas
 self:Call(true, function()
  env.SettingsPanel:Show()
  frame:SetParent(canvas)
  frame:ClearAllPoints()
  frame:SetAllPoints(canvas)
  frame:Show()
 end)
 if frame.OnRefresh then self:Dispatch(frame.OnRefresh) end
end

--- Closing the Settings panel (Escape): the page stays parented and shown, but is
--- no longer visible.
function World:CloseOptions()
 self:Log('close options page')
 self:Call(true, function() self.env.SettingsPanel:Hide() end)
end

local optionKinds = {
 MinimalSliderWithSteppersTemplate = 'slider',
 SettingsCheckboxTemplate = 'checkbox',
 UIPanelButtonTemplate = 'button',
}

--- The Options page's rows, top to bottom: {name, kind, row, control}.
function World:OptionRows()
 local rows = {}
 local page = self.optionsCategory and self.optionsCategory.frame
 for _, row in ipairs(page and page.children or {}) do
  if row.template == 'SettingsListElementTemplate' then
   local control = row.children[#row.children]
   rows[#rows + 1] = {name = row.Text.text, kind = control and optionKinds[control.template], row = row, control = control}
  end
 end
 return rows
end

function World:OptionRow(name)
 for _, entry in ipairs(self:OptionRows()) do
  if entry.name == name then return entry end
 end
 self:Log('option %s does not exist', name)
end

--- What a row's control shows: a slider's value or a checkbox's state.
function World:GetOption(name)
 local entry = self:OptionRow(name)
 if not entry then return nil end
 local control = entry.control
 if entry.kind == 'slider' then return control.Slider.value end
 if entry.kind == 'checkbox' then return control.checked end
end

--- The text next to a slider (its formatted value).
function World:GetOptionText(name)
 local entry = self:OptionRow(name)
 return entry and entry.control.RightText.text
end

--- Changes a control the way a mouse user does: drags a slider (the thumb stops
--- on steps) or clicks a checkbox to the wanted state.
function World:SetOption(name, value)
 self:Log('option %s = %s', name, Format(value))
 local entry = self:OptionRow(name)
 if not entry then return end
 local control = entry.control
 if entry.kind == 'slider' then
  local slider = control.Slider
  local step = slider:GetValueStep()
  local snapped = slider.min + math.floor((value - slider.min) / step + .5) * step
  self:Call(true, function() slider:SetValue(snapped, true) end)
 elseif entry.kind == 'checkbox' then
  if control:GetChecked() ~= value then control:Click('LeftButton') end
 else
  self:Log('option %s cannot be set', name)
 end
end

--- Clicks one of a row's parts by its parentKey: a slider's Back/Forward stepper,
--- or the label (Tooltip), which toggles a checkbox.
function World:ClickOptionPart(name, key)
 self:Log('click option %s %s', name, key)
 local entry = self:OptionRow(name)
 if not entry then return end
 if key == 'Tooltip' then
  entry.row.Tooltip:Fire('OnMouseUp', 'LeftButton')
 else
  entry.control[key]:Click('LeftButton')
 end
end

--- Clicks a push button on the Options page (a row's button or Defaults) by its text.
function World:ClickOption(buttonText)
 self:Log('click option %s', buttonText)
 local function Find(frame)
  for _, child in ipairs(frame.children) do
   if child.template == 'UIPanelButtonTemplate' and child:GetText() == buttonText then return child end
   local found = Find(child)
   if found then return found end
  end
 end
 local page = self.optionsCategory and self.optionsCategory.frame
 local button = page and Find(page)
 if button then return button:Click('LeftButton') end
 self:Log('option button %s does not exist', buttonText)
end

--- Moves the mouse onto a row's label (part 'Tooltip') or control, then off it.
function World:HoverOption(name, part)
 self:Log('hover option %s %s', name, part)
 local entry = self:OptionRow(name)
 if not entry then return end
 local frame = part == 'Tooltip' and entry.row.Tooltip or entry.control
 frame:Fire('OnEnter')
 frame:Fire('OnLeave')
end

function World:SetPage(page)
 self.page = page
 self:Log('native page = %d', page)
end

function World:OpenEditMode()
 self:Call(true, function() self.env.EditModeManagerFrame:Show() end)
end

function World:CloseEditMode()
 self:Call(true, function() self.env.EditModeManagerFrame:Hide() end)
end

--- Simulates a mouse drag of a named frame so its center ends at (x, y).
function World:DragFrame(name, x, y)
 local frame = self.env[name]
 if not frame:IsVisible() or not frame.mouse then self:Log('drag %s ignored (not visible or no mouse)', name) return end
 self:Log('drag %s to %s,%s', name, Number(x), Number(y))
 frame:Fire('OnDragStart', 'LeftButton')
 if frame.moving then frame.points = {CENTER = {rel = self.env.UIParent, relPoint = 'BOTTOMLEFT', x = x, y = y}} end
 frame:Fire('OnDragStop')
end

--- The icon cells of a display: child frames with an OnEnter script, in creation order.
function World:Cells(name)
 local cells = {}
 for _, child in ipairs(self.env[name].children) do
  if child.scripts.OnEnter then cells[#cells + 1] = child end
 end
 return cells
end

function World:CellScript(name, index, script, ...)
 local cell = self:Cells(name)[index]
 if not cell:IsVisible() or not cell.mouse then
  self:Log('%s on %s cell %d ignored (not visible or no mouse)', script, name, index)
  return
 end
 self:Log('%s on %s cell %d', script, name, index)
 cell:Fire(script, ...)
end

function World:SetAction(slot, info)
 self.actions[slot] = info
 self:Log('action slot %d = %s', slot, info and (info.texture or '?') or 'empty')
end

-------------------------------------------------------------------------------
-- Snapshot
-------------------------------------------------------------------------------

function World:FormatAttribute(value)
 if type(value) == 'userdata' and self.env.IsFrameHandle(value) then
  local frame = self.env.GetFrameHandleFrame(value)
  return 'handle of ' .. (frame and frame:HarnessLabel() or '?')
 end
 return Format(value)
end

function World:DumpFrame(frame, indent, out)
 local parts = {frame:HarnessLabel(), frame.kind}
 if frame.template ~= '' then parts[#parts + 1] = '[' .. frame.template .. ']' end
 parts[#parts + 1] = ('shown=%s visible=%s'):format(tostring(frame.shown), tostring(frame:IsVisible()))
 if frame.alpha ~= 1 then parts[#parts + 1] = 'alpha=' .. Number(frame.alpha) end
 if frame.scale ~= 1 then parts[#parts + 1] = 'scale=' .. Number(frame.scale) end
 if frame.mouse then parts[#parts + 1] = 'mouse' end
 if frame.enabled == false then parts[#parts + 1] = 'disabled' end
 if frame.checked ~= nil then parts[#parts + 1] = 'checked=' .. tostring(frame.checked) end
 if frame.value ~= nil then parts[#parts + 1] = 'value=' .. Number(frame.value) end
 if self.navIgnored[frame] then parts[#parts + 1] = 'nav-ignored' end
 if frame.width ~= 0 or frame.height ~= 0 then parts[#parts + 1] = ('size=%sx%s'):format(Number(frame.width), Number(frame.height)) end
 if next(frame.points) then parts[#parts + 1] = 'at ' .. FormatPoints(frame.points) end
 if frame.cooldownValue ~= nil then parts[#parts + 1] = 'cooldown=' .. Format(frame.cooldownValue) end
 out[#out + 1] = indent .. table.concat(parts, ' ')
 for _, name in ipairs(SortedKeys(frame.attributes)) do
  out[#out + 1] = indent .. '  @' .. name .. ' = ' .. self:FormatAttribute(frame.attributes[name])
 end
 local scripts = {}
 for name, fn in pairs(frame.scripts) do
  scripts[#scripts + 1] = name .. (self:IsAddonFunction(fn) and '' or '(client)')
 end
 for name, list in pairs(frame.hooks) do if #list > 0 then scripts[#scripts + 1] = name .. '(hook)' end end
 table.sort(scripts)
 if #scripts > 0 then out[#out + 1] = indent .. '  scripts: ' .. table.concat(scripts, ' ') end
 local events = SortedKeys(frame.events)
 if #events > 0 then out[#out + 1] = indent .. '  events: ' .. table.concat(events, ' ') end
 for _, region in ipairs(frame.regions) do
  local r = {region.kind}
  if region.layer then r[#r + 1] = region.layer end
  if not region.shown then r[#r + 1] = 'hidden' end
  if region.alpha ~= 1 then r[#r + 1] = 'alpha=' .. Number(region.alpha) end
  if region.atlas then r[#r + 1] = 'atlas=' .. region.atlas end
  if region.texture then r[#r + 1] = 'texture=' .. Format(region.texture) end
  if region.text then r[#r + 1] = 'text=' .. Format(region.text) end
  if region.width then r[#r + 1] = ('size=%sx%s'):format(Number(region.width), Number(region.height or 0)) end
  if region.masks > 0 then r[#r + 1] = 'masks=' .. region.masks end
  if next(region.points) then r[#r + 1] = 'at ' .. FormatPoints(region.points) end
  out[#out + 1] = indent .. '  - ' .. table.concat(r, ' ')
 end
 for _, child in ipairs(frame.children) do
  if not child.name then self:DumpFrame(child, indent .. '    ', out) end
 end
end

function World:Snapshot(label)
 local out = {}
 out[#out + 1] = ('== snapshot: %s (t=%d combat=%s lockdown=%s) =='):format(label, self.nowMs, tostring(self.combat), tostring(self.lockdown))
 out[#out + 1] = 'bindings:'
 local keys = {}
 for _, o in ipairs(self.overrides) do keys[o.key] = true end
 for key in pairs(self.bindings) do keys[key] = true end
 for _, key in ipairs(SortedKeys(keys)) do
  local action, o = self:Resolve(key)
  local detail = o and (' [override by ' .. o.owner:HarnessLabel() .. (o.priority and ', priority' or '') .. ']') or ' [base]'
  local name = (action or ''):match('^CLICK (.+):')
  local target = name and self.env[name]
  if IsFrame(target) and target.attributes.action then
   detail = detail .. ' fires slot ' .. Format(target.attributes.action)
  end
  out[#out + 1] = '  ' .. key .. ' -> ' .. tostring(action) .. detail
 end
 out[#out + 1] = 'drivers:'
 local drivers = {}
 for frame, list in pairs(self.drivers) do
  for attribute, macro in pairs(list) do
   drivers[#drivers + 1] = ('  %s %s = %q'):format(frame:HarnessLabel(), attribute, macro)
  end
 end
 table.sort(drivers)
 for _, line in ipairs(drivers) do out[#out + 1] = line end
 out[#out + 1] = '  manager updatetime = ' .. Format(self.env.SecureStateDriverManager.attributes.updatetime)
 out[#out + 1] = 'native:'
 for _, name in ipairs({'leftBar', 'rightBar', 'stanceBar', 'mainBar'}) do
  out[#out + 1] = ('  %s focus alpha = %s'):format(name, Number(self.bars[name].BackgroundFocus.alpha))
 end
 out[#out + 1] = '  tooltip owner = ' .. (self.env.GameTooltip.owner and self.env.GameTooltip.owner:HarnessLabel() or 'none')
 out[#out + 1] = '  cursor = ' .. tostring(self.cursor)
 out[#out + 1] = 'saved variables:'
 local db = self.env.GamepadQuickBarsDB
 if type(db) == 'table' then Serialize(db, '  ', out) else out[#out + 1] = '  ' .. Format(db) end
 out[#out + 1] = 'frames:'
 local frames = {}
 for _, frame in ipairs(self.frames) do
  if not frame.native and (frame.name or not frame.parent) then frames[#frames + 1] = frame end
 end
 table.sort(frames, function(a, b)
  if (a.name ~= nil) ~= (b.name ~= nil) then return a.name ~= nil end
  if a.name then return a.name < b.name end
  return a.id < b.id
 end)
 for _, frame in ipairs(frames) do self:DumpFrame(frame, '  ', out) end
 for _, line in ipairs(out) do self.output[#self.output + 1] = line end
end

-------------------------------------------------------------------------------
-- Construction: globals the addon and Blizzard's code see
-------------------------------------------------------------------------------

local luaGlobals = {
 'assert', 'error', 'ipairs', 'next', 'pcall', 'select', 'tonumber', 'tostring',
 'type', 'unpack', 'xpcall', 'rawget', 'rawset', 'rawequal', 'setmetatable', 'getmetatable',
 'newproxy', 'setfenv', 'getfenv', 'loadstring', 'math',
}

-- WoW's global aliases for math and string functions.
local function AddAliases(env)
 for _, name in ipairs({'abs', 'acos', 'asin', 'atan', 'atan2', 'ceil', 'cos', 'deg', 'exp', 'floor',
  'frexp', 'ldexp', 'log', 'log10', 'max', 'min', 'rad', 'random', 'sin', 'tan'}) do
  env[name] = math[name]
 end
 env.mod = math.fmod
 env.format, env.gmatch, env.gsub = string.format, string.gmatch, string.gsub
 env.strbyte, env.strchar, env.strfind, env.strlen = string.byte, string.char, string.find, string.len
 env.strlower, env.strmatch, env.strrep, env.strrev = string.lower, string.match, string.rep, string.reverse
 env.strsub, env.strupper = string.sub, string.upper
 env.strlenutf8 = string.len
 env.strcmputf8i = function(a, b) a, b = a:lower(), b:lower(); return a < b and -1 or a > b and 1 or 0 end
 env.strtrim = function(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end
 env.strconcat = function(...) return table.concat({...}) end
 env.strjoin = function(sep, ...) return table.concat({...}, sep) end
 env.strsplit = function(sep, s)
  local parts = {}
  for part in (s .. sep):gmatch('(.-)' .. sep:gsub('%p', '%%%0')) do parts[#parts + 1] = part end
  return unpack(parts)
 end
end

function World:BuildSecurity()
 local world, env = self, self.env
 local function ScrubOne(v)
  local t = type(v)
  if t == 'string' or t == 'number' or t == 'boolean' then return v end
  return nil
 end
 env.issecure = function() return world.secure end
 env.issecretvalue = function() return false end
 env.forceinsecure = function() world.secure = false end
 env.scrub = function(...)
  local values = Pack(...)
  for i = 1, values.n do values[i] = ScrubOne(values[i]) end
  return unpack(values, 1, values.n)
 end
 env.mapvalues = function(fn, ...)
  local values = Pack(...)
  for i = 1, values.n do values[i] = fn(values[i]) end
  return unpack(values, 1, values.n)
 end
 env.geterrorhandler = function() return function(err) world:Log('ERROR %s', tostring(err)) end end
 env.securecall = function(fn, ...)
  if type(fn) == 'string' then fn = env[fn] end
  local saved = world.secure
  local results = Pack(pcall(fn, ...))
  world.secure = saved
  if not results[1] then env.geterrorhandler()(results[2]) return end
  return unpack(results, 2, results.n)
 end
 env.loadstring_untainted = loadstring
 env.GetGlobalEnvironment = function() return env end
 env.GetFrameMetatable = function() return FrameMT end
 env.GetButtonMetatable = function() return FrameMT end
 env.CopyTable = function(t) return DeepCopy(t) end
 env.wipe = function(t) for k in next, t do t[k] = nil end return t end
 env.table.wipe = env.wipe
 env.C_Widget = {IsFrameWidget = IsFrame}
 env.SecureCmdOptionParse = function(text) return world:EvaluateMacro(text) end
 env.SecureButton_GetUnit = function() return nil end
 env.SecureButton_GetModifiedAttribute = function(frame, name) return frame:GetAttribute(name) end
 env.UnitExists = function() return false end
 env.UnitIsVisible = function() return false end
 for _, name in ipairs({'C_Item', 'C_Spell', 'C_AssistedCombat', 'C_TransmogOutfitInfo', 'C_Container', 'C_EquipmentSet'}) do
  env[name] = {}
 end
end

function World:BuildNative(options)
 local world, env = self, self.env
 local UIParent = self:NativeFrame('Frame', 'UIParent')
 UIParent.width, UIParent.height = options.screenWidth or 1600, options.screenHeight or 900

 self.bars = {}
 local function Bar(name, base)
  local bar = self:NativeFrame('Frame', nil, UIParent)
  bar.scale = options.nativeBarScale or 1
  bar.barName = name
  -- GamepadActionBarTemplate is frameStrata="LOW"; Blizzard raises the active bar to
  -- frame level 5 (ActionBar.lua HIGHLIGHT_ACTIVE_FRAME_LEVEL).
  bar.strata, bar.level = 'LOW', 5
  bar.HarnessLabel = function() return 'native ' .. name end
  bar.BackgroundFocus = bar:CreateTexture(nil, 'BACKGROUND')
  bar.buttons = {}
  for i = 1, 8 do
   local button = {SlotArt = bar:CreateTexture(nil, 'BACKGROUND')}
   button.SlotArt:SetAtlas(('native-%s-slot%d'):format(name, i))
   function button:GetGamepadPageUnitSlotID() return base + i end
   bar.buttons[i] = button
  end
  function bar:GetActionButtonByIndex(i) return self.buttons[i] end
  self.bars[name] = bar
  return bar
 end
 local leftBar, rightBar, stanceBar = Bar('leftBar', 0), Bar('rightBar', 8), Bar('stanceBar', 16)
 local mainBar = Bar('mainBar', 24)
 -- The stance bar is reparented onto the action bar it overrides at runtime
 -- (GamepadOverrideBarMixin:UpdateOverrideBarPositioning), and reparenting drops its
 -- LOW strata for the parent's, which is UIParent's MEDIUM.
 stanceBar.strata = 'MEDIUM'
 -- Each button's TextOverlayContainer is frameLevel 500 in Blizzard's ActionButtonTemplate
 -- (Blizzard_ActionBar/Mainline/ActionButtonTemplate.xml); in game it reads 501.
 stanceBar.textOverlay = self:NativeFrame('Frame', nil, stanceBar)
 stanceBar.textOverlay:SetFrameLevel(501)
 -- world.stanceTarget: which action bar the stance bar overrides (default 'leftBar').
 local function StanceTarget() return world.stanceTarget == 'rightBar' and rightBar or leftBar end
 function stanceBar:IsBarActivelyOverridingActionBar(bar) return world.stanceOverriding and bar == StanceTarget() end

 local page = {actionBars = {leftBar = leftBar, rightBar = rightBar, stanceBar = stanceBar}}
 -- Compact mode stacks every action bar on this anchor (PageUnit.lua RefreshCompactLayout).
 page.BottomCenteredAnchor = self:NativeFrame('Frame', nil, UIParent)
 page.BottomCenteredAnchor:SetPoint('CENTER', UIParent, 'BOTTOMLEFT', 800, 120)
 function page:GetCurrentPage() return world.page end
 setmetatable(page, {__index = function(_, key)
  if key ~= 'activeBar' then return nil end
  local function Shown(standard) return world.stanceActive and StanceTarget() == standard and stanceBar or standard end
  if world.keys.PADLTRIGGER and not world.keys.PADRTRIGGER then return Shown(leftBar) end
  if world.keys.PADRTRIGGER and not world.keys.PADLTRIGGER then return Shown(rightBar) end
  return mainBar
 end})

 local main = self:NativeFrame('Frame', 'GamepadMainActionBarFrame', UIParent)
 main.PageUnit = page
 main.editModeActive = false
 main.showHighlight = options.showHighlight ~= false
 -- Edit Mode "Enable Action Bar Scaling"; on in the preset layouts.
 main.shouldExpand = options.shouldExpand ~= false
 -- Edit Mode "Compact"; off in the preset layouts.
 main.useCompactLayout = options.compact == true

 env.GamepadActionBarBindingUtil = {
  GetGamepadStorageSlotIndexFromPageAndPageUnitSlotID = function(p, id) return p * 100 + id end,
 }
 env.C_GamepadUI = {IsValidGamepadActionStorageSlotIndex = function() return true end}
 env.GamepadSharedUtility = {InputBindingManager = {
  IsOnlyCoreBindingSetActive = function() return world.coreBindingsOnly end,
 }}
 env.GamepadMode = {
  IsLeftModifierDown = function() return world.keys.PADLTRIGGER == true end,
  IsRightModifierDown = function() return world.keys.PADRTRIGGER == true end,
 }

 local nav = self:NativeFrame('Frame', 'SmartNavigation', UIParent)
 nav.shown = false
 local navButton = self:NativeFrame('Frame', nil, UIParent)
 function nav:GetCurrentButton() return navButton end

 -- EditModeManagerFrame's own OnShow/OnHide enter/exit Edit Mode on every
 -- registered system before any addon hook runs; the gamepad main bar is one
 -- (EditModeGamepadMainActionBarSystemMixin:OnEditModeEnter sets editModeActive).
 -- Source: wow-ui-source@forever 1.60.1.71139, Blizzard_EditMode/Shared/
 -- EditModeManager.lua:128-146 and EditModeSystemTemplates.lua:1264-1276.
 local editMode = self:NativeFrame('Frame', 'EditModeManagerFrame', UIParent)
 editMode.shown = false
 editMode:SetScript('OnShow', function()
  main.editModeActive = true
 end)
 editMode:SetScript('OnHide', function() main.editModeActive = false end)

 local tooltip = {owner = nil}
 function tooltip:SetOwner(owner) self.owner = owner end
 function tooltip:IsOwned(owner) return self.owner == owner end
 function tooltip:Hide() if self.owner then world:Log('tooltip hidden') end self.owner = nil end
 function tooltip:SetAction(slot) world:Log('tooltip shows action slot %s', Format(slot)) return true end
 env.GameTooltip = tooltip
 -- The Settings panel's own tooltip (Blizzard_Settings_Shared/Blizzard_SettingsPanel.xml).
 local settingsTooltip = {owner = nil}
 function settingsTooltip:Hide() self.owner = nil end
 AddTooltipLines(world, settingsTooltip, 'SettingsTooltip')
 env.SettingsTooltip = settingsTooltip

 -- Blizzard_GamepadSmartNavigation/Utility.lua: these setters go through
 -- SecureHelper, which addon code may call out of combat; in combat the call is blocked.
 local function NavSetter(name, apply)
  env[name] = function(frame, ...)
   if world.lockdown and not world.secure then world:Log('BLOCKED %s on %s', name, frame:HarnessLabel()) return end
   apply(frame, ...)
  end
 end
 NavSetter('SmartNavigation_MarkFrameIgnored', function(frame) world.navIgnored[frame] = true end)
 -- SmartNavigation:RefreshButtonGroups is a SecureHelper:WrapFunction.
 function nav:RefreshButtonGroups()
  if world.lockdown and not world.secure then world:Log('BLOCKED SmartNavigation:RefreshButtonGroups') return end
  world:Log('smart navigation refreshed')
 end

 -- The Settings panel: a canvas category's frame is parented to the panel's
 -- canvas while it is the displayed category (SettingsPanelMixin:DisplayLayout).
 local panel = self:NativeFrame('Frame', 'SettingsPanel', UIParent)
 panel.shown = false
 panel.Container = self:NativeFrame('Frame', nil, panel)
 panel.Container.SettingsCanvas = self:NativeFrame('Frame', nil, panel.Container)
 env.GameTooltip_SetDefaultAnchor = function(tt, owner) tt.owner = owner end
end

function World:BuildAPI()
 local world, env = self, self.env
 env.print = function(...)
  local parts = {}
  for i = 1, select('#', ...) do parts[i] = tostring((select(i, ...))) end
  world:Log('PRINT %s', table.concat(parts, ' '))
 end
 env.CreateFrame = function(kind, name, parent, template) return world:CreateFrame(kind, name, parent, template) end
 env.InCombatLockdown = function() return world.lockdown end
 env.GetTime = function() return world.nowMs / 1000 end
 env.IsKeyDown = function(key) return world.keys[key] == true end
 env.GetCurrentKeyBoardFocus = function() return world.keyboardFocus end
 env.C_CVar = {
  GetCVar = function(name) return world.cvars[name] end,
  GetCVarBool = function(name) return world.cvars[name] == '1' end,
 }
 -- Blizzard_SharedXML/Shared/GamepadConstants.lua (loads before any addon).
 env.GAMEPAD_FACE_RIGHT, env.GAMEPAD_FACE_BOTTOM, env.GAMEPAD_FACE_LEFT, env.GAMEPAD_FACE_TOP = 'PAD2', 'PAD1', 'PAD3', 'PAD4'
 env.GAMEPAD_DPAD_RIGHT, env.GAMEPAD_DPAD_BOTTOM, env.GAMEPAD_DPAD_LEFT, env.GAMEPAD_DPAD_TOP = 'PADDRIGHT', 'PADDDOWN', 'PADDLEFT', 'PADDUP'
 env.GAMEPAD_SHOULDER_LEFT, env.GAMEPAD_SHOULDER_RIGHT = 'PADLSHOULDER', 'PADRSHOULDER'
 env.GAMEPAD_TRIGGER_LEFT, env.GAMEPAD_TRIGGER_RIGHT = 'PADLTRIGGER', 'PADRTRIGGER'
 env.C_GamePad = {
  ButtonBindingToIndex = function(key)
   if world.hiddenButtons[key] then return nil end
   return buttonIndex[key]
  end,
  IsEnabled = function() return true end,
  GetDeviceMappedState = function()
   if world.options.noGamepadState then return nil end
   local buttons = {}
   for name, index in next, buttonIndex do buttons[index + 1] = world.keys[name] == true end
   for i = 1, buttonCount do if buttons[i] == nil then buttons[i] = false end end
   return {name = 'Harness Pad', labelStyle = 'Generic', buttonCount = buttonCount, axisCount = 0, stickCount = 0,
    buttons = buttons, axes = {}, sticks = {}}
  end,
 }
 env.SlashCmdList = {}

 env.SetOverrideBindingClick = function(owner, priority, key, buttonName, mouseButton)
  if world.lockdown and not world.secure then world:Log('BLOCKED SetOverrideBindingClick %s', key) return end
  world:SetOverride(owner, priority, key, 'CLICK ' .. buttonName .. ':' .. (mouseButton or 'LeftButton'))
 end
 env.ClearOverrideBindings = function(owner)
  if world.lockdown and not world.secure then world:Log('BLOCKED ClearOverrideBindings') return end
  world:ClearOverrides(owner)
 end
 env.GetBindingAction = function(key, checkOverride)
  if checkOverride then return world:Resolve(key) or '' end
  return world.bindings[key] or ''
 end
 env.GetBindingKey = function(action)
  local found = {}
  for _, key in ipairs(SortedKeys(world.bindings)) do
   if world.bindings[key] == action then found[#found + 1] = key end
  end
  return found[1], found[2]
 end

 local function Info(slot) return world.actions[slot] end
 env.C_ActionBar = {
  HasAction = function(slot) return Info(slot) ~= nil end,
  GetActionTexture = function(slot) local i = Info(slot) return i and i.texture end,
  UsesActionText = function(slot) local i = Info(slot) return i ~= nil and i.text ~= nil end,
  GetActionText = function(slot) local i = Info(slot) return i and i.text end,
  GetActionDisplayCount = function(slot) local i = Info(slot) return i and i.count or '' end,
  GetActionCooldownDuration = function(slot) local i = Info(slot) return i and i.cooldown end,
 }
 env.GetCursorInfo = function() return world.cursor end
 env.PlaceAction = function(slot)
  world:Log('PlaceAction %s (cursor %s)', Format(slot), tostring(world.cursor))
  world.actions[slot] = {texture = world.cursor}
  world.cursor = nil
  world:FireEvent('ACTIONBAR_SLOT_CHANGED', slot)
 end
 env.PickupAction = function(slot, copy)
  world:Log('PickupAction %s copy=%s', Format(slot), tostring(copy))
  local info = world.actions[slot]
  world.cursor = info and info.texture or nil
  if not copy then world.actions[slot] = nil end
  world:FireEvent('ACTIONBAR_SLOT_CHANGED', slot)
 end
 -- Settings: the client setting reader Display.lua uses, plus the canvas
 -- registration Options.lua uses (Blizzard_Settings_Shared/Blizzard_Settings.lua).
 -- The category is recorded in world.optionsCategory; World:OpenOptions shows it.
 env.Settings = {
  GetValue = function(name) return world.clientSettings[name] end,
  RegisterCanvasLayoutCategory = function(frame, name)
   assert(IsFrame(frame), 'a canvas category needs a frame')
   return {name = name, frame = frame, registered = false}
  end,
  RegisterAddOnCategory = function(category)
   category.registered = true
   world.optionsCategory = category
  end,
 }
 -- Blizzard_SharedXML/Shared/Slider/MinimalSlider.lua
 env.MinimalSliderWithSteppersMixin = {
  Label = {Left = 1, Right = 2, Top = 3, Min = 4, Max = 5},
  Event = {OnValueChanged = 'OnValueChanged', OnInteractStart = 'OnInteractStart', OnInteractEnd = 'OnInteractEnd'},
 }
 env.CreateMinimalSliderFormatter = function(_, value)
  if value == nil then return function(v) return v end end
  if type(value) == 'function' then return value end
  return function() return value end
 end
 -- Blizzard_SharedXML/SharedTooltipTemplates.lua: each adds one line.
 local function AddLine(tooltip, text) tooltip:AddLine(text) end
 env.GameTooltip_AddHighlightLine, env.GameTooltip_AddNormalLine = AddLine, AddLine
 env.PlaySound = function() end
 env.SOUNDKIT = {IG_MAINMENU_OPTION_CHECKBOX_ON = 856, IG_MAINMENU_OPTION_CHECKBOX_OFF = 857}
 env.SETTINGS_DEFAULTS = 'Defaults'
 -- Blizzard_SharedXML/EventUtil.lua: runs now if the addon is loaded, else on its ADDON_LOADED.
 env.EventUtil = {ContinueOnAddOnLoaded = function(name, callback)
  if world.loadedAddons[name] then return callback() end
  world.addonLoadedCallbacks[name] = world.addonLoadedCallbacks[name] or {}
  table.insert(world.addonLoadedCallbacks[name], callback)
 end}
 -- Only records which texture kit a frame was given (Blizzard_SharedXML/NineSlice.lua).
 env.NineSliceUtil = {ApplyLayout = function(container, _, textureKit) container.nineSliceKit = textureKit end}
 env.IsModifiedClick = function() return world.modifiedClick end
 env.IsAnyIconSelectorPopupFrameShown = function() return false end
end

local function ReadFile(path)
 local handle = assert(io.open(path, 'r'))
 local text = handle:read('*a')
 handle:close()
 return text
end

--- Parses the real SecureHandlerTemplates.xml into templates. Inline script
--- bodies are compiled as Blizzard code; function="Name" scripts are looked
--- up in the environment when a template is applied.
function World:LoadTemplates(path)
 local xml = ReadFile(path)
 local chunkName = '@' .. blizzardDir .. '/' .. blizzardTemplates
 for tag, name, attributes, body in xml:gmatch('<(%a+) name="([^"]+)"([^>]*)>(.-)</%1>') do
  local template = {kind = tag, inherits = attributes:match('inherits="([^"]+)"'), scripts = {}}
  local w, h = body:match('<Size x="(%d+)" y="(%d+)"/>')
  if w then template.width, template.height = tonumber(w), tonumber(h) end
  for script, fn in body:gmatch('<(On%a+) function="([^"]+)"/>') do template.scripts[script] = fn end
  for script, code in body:gmatch('<(On%a+)>(.-)</%1>') do
   local factory = assert(loadstring('return function(' .. scriptParams[script] .. ')\n' .. code .. '\nend', chunkName))
   setfenv(factory, self.env)
   template.scripts[script] = factory()
  end
  self.templates[name] = template
 end
end

--- Loads Blizzard's restricted environment into this world, as secure code.
function World:LoadBlizzard()
 local dir = self.options.framexmlDir
 -- RestrictedExecution.lua rewrites the string metatable process-wide; give
 -- every world a fresh one so worlds do not see each other's changes.
 debug.setmetatable('', {__index = string})
 local shared = {}
 self.creatingNative = true
 for _, file in ipairs(blizzardFiles) do
  local chunk = assert(loadstring(ReadFile(dir .. '/' .. file), '@' .. blizzardDir .. '/' .. file))
  setfenv(chunk, self.env)
  self:Call(true, chunk, blizzardDir, shared)
 end
 self.creatingNative = nil
 self:LoadTemplates(dir .. '/' .. blizzardTemplates)
 -- Observe (not change) driver registration so snapshots can list drivers.
 local env, world = self.env, self
 local register, unregister = env.RegisterAttributeDriver, env.UnregisterAttributeDriver
 env.RegisterAttributeDriver = function(frame, attribute, values)
  if not (world.lockdown and not world.secure) and attribute and values and attribute:sub(1, 1) ~= '_' then
   world.drivers[frame] = world.drivers[frame] or {}
   world.drivers[frame][attribute] = values
   world:Log('register driver %s %s = %q', frame:HarnessLabel(), attribute, values)
  end
  return register(frame, attribute, values)
 end
 env.UnregisterAttributeDriver = function(frame, attribute)
  if not (world.lockdown and not world.secure) and world.drivers[frame] then
   if attribute then world.drivers[frame][attribute] = nil else world.drivers[frame] = nil end
   world:Log('unregister driver %s %s', frame:HarnessLabel(), tostring(attribute))
  end
  return unregister(frame, attribute)
 end
end

--- Creates a fresh client. Options:
---   addonDir          path to the addon folder (required)
---   framexmlDir       folder holding the fetched Blizzard files (required)
---   db                saved variables to preload (GamepadQuickBarsDB)
---   noGamepadState    GetDeviceMappedState returns nil (no controller state)
---   hiddenButtons     {key = true} that ButtonBindingToIndex cannot resolve
---   showHighlight     native bar "Show Highlight" setting (default true)
---   shouldExpand      native bar "Enable Action Bar Scaling" setting (default true)
---   compact           native bar "Compact" setting (default false)
---   nativeBarScale    scale of the native action bars relative to UIParent (default 1)
---   screenWidth/Height
function M.New(options)
 local world = setmetatable({
  options = options, output = {}, failures = 0, nowMs = 0,
  frames = {}, nextId = 0, secure = false, origins = setmetatable({}, {__mode = 'k'}),
  templates = {
   SecureFrameTemplate = {protected = true, scripts = {}},
   SecureActionButtonTemplate = {protected = true, scripts = {OnClick = SecureActionButtonOnClick}},
   CooldownFrameTemplate = {scripts = {}},
   NineSliceCodeTemplate = {scripts = {}},
   SettingsListElementTemplate = {scripts = {}, build = BuildListElement},
   SettingsCheckboxTemplate = {width = 30, height = 29, scripts = {}, build = BuildCheckbox},
   MinimalSliderWithSteppersTemplate = {scripts = {}, build = BuildSlider},
   UIPanelButtonTemplate = {scripts = {}, build = BuildPanelButton},
  },
  combat = false, lockdown = false, keys = {}, pressed = {},
  conditions = {dead = false, vehicleui = false, overridebar = false, possessbar = false, petbattle = false},
  cvars = {InputDeviceInterfaceStyle = '1', GamePadEmulateAlt = 'NONE', GamePadEmulateCtrl = 'NONE', GamePadEmulateShift = 'NONE', UberTooltips = '1'},
  overrides = {}, bindings = {}, seq = 0, drivers = {},
  actions = {}, page = 1, coreBindingsOnly = true, keyboardFocus = nil, cursor = nil,
  clientSettings = {lockActionBars = false}, modifiedClick = false,
  optionsCategory = nil, loadedAddons = {}, addonLoadedCallbacks = {},
  navIgnored = {},
  hiddenButtons = options.hiddenButtons or {},
 }, World)

 local env = {}
 for _, name in ipairs(luaGlobals) do env[name] = _G[name] end
 -- Private copies: Blizzard's code adds fields to `string` and `table`.
 env.string, env.table = DeepCopy(string), DeepCopy(table)
 -- Deterministic pairs: the client's iteration order is arbitrary, and LuaJIT's
 -- varies with process state, so all code sees keys in sorted order. A
 -- refactor that iterates the same tables therefore produces the same trace.
 env.pairs = SortedPairs
 env._G = env
 world.env = env

 AddAliases(env)
 world:BuildSecurity()
 world:BuildAPI()
 world:BuildNative(options)
 world:LoadBlizzard()

 -- Page 3 slots of both trigger action bars start with something on them.
 for i = 1, 8 do
  world.actions[300 + i] = {texture = 'icon-left-' .. i}
  world.actions[308 + i] = {texture = 'icon-right-' .. i}
 end
 world.actions[302].text = 'Macro'
 world.actions[303].count = 5
 return world
end

--- Loads the addon's .toc files into this world (files only; no events).
function World:LoadAddon()
 local dir = self.options.addonDir
 local addon = dir:match('([^/]+)/*$')
 self.addonName = addon
 self.addonPrefix = '@' .. addon .. '/'
 self.ns = {}
 local files = {}
 for line in ReadFile(dir .. '/' .. addon .. '.toc'):gmatch('[^\n]+') do
  line = line:match('^%s*(.-)%s*$')
  if line ~= '' and not line:find('^#') then files[#files + 1] = line end
 end
 for _, file in ipairs(files) do
  if file:find('%.lua$') then
   local chunk = assert(loadstring(ReadFile(dir .. '/' .. file), self.addonPrefix .. file))
   setfenv(chunk, self.env)
   self:Call(false, chunk, addon, self.ns)
  end
 end
 -- The file list is not logged: a refactor that moves code between files must
 -- still produce identical recordings.
 self:Log('loaded %s', addon)
end

--- Saved variables arrive, then the login event sequence runs.
function World:Login()
 if self.options.db then self.env.GamepadQuickBarsDB = self.options.db end
 self:FireEvent('ADDON_LOADED', self.addonName)
 self.loadedAddons[self.addonName] = true
 for _, callback in ipairs(self.addonLoadedCallbacks[self.addonName] or {}) do self:Dispatch(callback) end
 self.addonLoadedCallbacks[self.addonName] = nil
 self:FireEvent('PLAYER_LOGIN')
 self:FireEvent('PLAYER_ENTERING_WORLD', true, false)
 self:Advance(50)
end

function World:Output() return table.concat(self.output, '\n') .. '\n' end

M.World = World
return M
