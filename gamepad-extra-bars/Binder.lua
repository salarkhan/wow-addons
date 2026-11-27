local _, ns = ...

-- Binder.lua: the secure frames that carry the flyout's key bindings. Addons may
-- not change bindings in combat, so there are two kinds:
--
--   owner    one secure frame for both sides that carries override bindings OUT of
--            combat. Gesture.lua/Flyout.lua open it from normal code; it clears its
--            bindings and hides itself the moment combat starts.
--   holder   one secure frame per side (side.holder) that carries the bindings IN
--            combat. Its restricted snippets (strings below) bind the keys and show
--            the holder; showing is what means "open". They are triggered by the
--            sampler in CombatTap.lua or by the manual "Hold ... in combat" keybinding.
--
-- Each kind clicks its own eight SecureActionButtons; button i fires the Page 3
-- slot behind ns.keys[i]. Frame names are part of the addon's API (Bindings.xml
-- and players' saved keybindings refer to them), so they must not change.
--
-- Public API (ns.binder): ShowOwner, BindOwner, HideOwner, OwnerShown,
-- CreateHolder, ArmHolder, and the hook slot onHolderShown(side, shown).

local binder = {}
ns.binder = binder
local layout, keys = ns.layout, ns.keys
-- Anchor for the invisible 1x1 secure frames: far enough off-screen to never be seen or clicked.
local offscreen = -100
-- owner: the out-of-combat frame (created on first open). buttons[i]: its action buttons.
local owner
local buttons = {}

-- Hook slot, filled in by Flyout.lua: called from a holder's OnShow/OnHide so the
-- cosmetic display and the native highlight follow the secure state.
binder.onHolderShown = nil

-- Restricted snippets that run on a holder frame in combat (these strings execute in
-- the secure environment, not as normal addon code).
--   combatRelease  unbind and hide the holder; ends the flyout.
--   combatOpen     if allowed (ready, in combat, other side not open), bind each key
--                  (plus the modifier-prefixed spelling when `tap` is set) to the
--                  holder's action buttons and show it. Showing is what means "open".
--   combatHold     click handler for the manual hold keybinding: down opens, up releases.
local combatRelease = [[
 if self:IsShown() then
  self:ClearBindings()
  self:Hide()
 end
]]
local combatOpen = [[
 local tap = ...
 if self:IsShown() or not self:GetAttribute('ready') or self:GetAttribute('state-combat') ~= 'combat' then return end
 local other = self:GetFrameRef('other')
 if other and other:IsShown() then return end
 for i = 1, 8 do
  local key = self:GetAttribute('key' .. i)
  if key then
   local target = self:GetAttribute('button' .. i)
   self:SetBindingClick(true, key, target, 'LeftButton')
   local prefix = tap and self:GetAttribute('tap-prefix')
   if prefix and prefix ~= '' then self:SetBindingClick(true, prefix .. key, target, 'LeftButton') end
  end
 end
 self:Show()
]]
local combatHold = [[
 local holder = self:GetFrameRef('holder')
 if down then holder:RunAttribute('open') else holder:RunAttribute('release') end
]]

--- Builds the out-of-combat owner frame and its eight secure action buttons
--- (created once, on first open). It clears its bindings and hides on entering combat.
local function CreateOwner()
 owner = CreateFrame('Frame', 'GamepadExtraBarsOwner', UIParent, 'SecureHandlerStateTemplate')
 owner:Hide()
 owner:SetSize(layout.width, layout.height)
 owner:SetAttribute('_onstate-combat', [[
  if newstate == 'combat' then self:ClearBindings(); self:Hide() end
 ]])
 RegisterStateDriver(owner, 'combat', '[combat] combat; peaceful')
 for i, icon in ipairs(layout.icons) do
  local button = CreateFrame('Button', 'GamepadExtraBarsAction' .. i, owner, 'SecureActionButtonTemplate')
  buttons[i] = button
  button:SetSize(32, 32)
  button:SetPoint('CENTER', owner, 'CENTER', icon.x, icon.y + layout.contentOffsetY)
  button:RegisterForClicks('AnyDown', 'AnyUp')
  button:SetAttribute('type', 'action')
  button:SetAttribute('useOnKeyDown', true)
  button:SetAttribute('actionpage', 1)
  button:EnableMouse(false)
 end
end

--- Out of combat: creates the owner on first use, places it over the side's flyout,
--- points its buttons at `slots` and shows it. Bindings come separately (BindOwner).
---@param side table
---@param slots table  slots[1..8], absolute action slot numbers
function binder.ShowOwner(side, slots)
 if not owner then CreateOwner() end
 local x, y, scale = ns.display.ResolvePlacement(side)
 owner:SetScale(scale)
 owner:ClearAllPoints()
 owner:SetPoint('CENTER', UIParent, 'BOTTOMLEFT', x / scale, y / scale)
 for i, button in ipairs(buttons) do button:SetAttribute('action', slots[i]) end
 owner:Show()
end

--- Installs the owner's override bindings for the eight keys, then verifies each
--- one actually took effect (another addon or the user's own bindings could win).
--- Returns false at the first binding that did not.
---@return boolean
function binder.BindOwner()
 for i, key in ipairs(keys) do SetOverrideBindingClick(owner, true, key, buttons[i]:GetName(), 'LeftButton') end
 if GetBindingAction then
  for i, key in ipairs(keys) do
   local binding = GetBindingAction(key, true)
   if not ns.Safe(binding) or binding ~= 'CLICK ' .. buttons[i]:GetName() .. ':LeftButton' then return false end
  end
 end
 return true
end

--- Out of combat: clears the owner's override bindings and hides it.
function binder.HideOwner()
 ClearOverrideBindings(owner)
 owner:Hide()
end

--- True while the out-of-combat owner is shown (i.e. its flyout is open).
---@return boolean
function binder.OwnerShown()
 return owner ~= nil and owner:IsShown()
end

--- Builds the secure holder for a side: the frame, eight secure action buttons it
--- clicks, and the invisible click-button the manual "Hold ... in combat" keybinding
--- points at. Links the two holders to each other so only one can be open at a time.
--- Its OnShow/OnHide report to binder.onHolderShown.
---@param side table
---@return table holder
function binder.CreateHolder(side)
 local holder = CreateFrame('Frame', side.combatButton .. 'Owner', UIParent, 'SecureHandlerStateTemplate')
 holder:Hide()
 holder:SetSize(1, 1)
 holder:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', offscreen, offscreen)
 holder:SetAttribute('release', combatRelease)
 holder:SetAttribute('open', combatOpen)
 holder:SetAttribute('_onstate-combat', [[if newstate ~= 'combat' then self:RunAttribute('release') end]])
 RegisterStateDriver(holder, 'combat', ns.combatStateMacro)
 holder:SetScript('OnShow', function() binder.onHolderShown(side, true) end)
 holder:SetScript('OnHide', function() binder.onHolderShown(side, false) end)
 holder.actions = {}
 for i = 1, #keys do
  local button = CreateFrame('Button', side.combatButton .. 'Action' .. i, holder, 'SecureActionButtonTemplate')
  button:SetAllPoints(holder)
  button:RegisterForClicks('AnyDown', 'AnyUp')
  button:SetAttribute('type', 'action')
  button:SetAttribute('actionpage', 1)
  button:SetAttribute('useOnKeyDown', true)
  button:EnableMouse(false)
  holder.actions[i] = button
  holder:SetAttribute('button' .. i, button:GetName())
 end
 local bind = CreateFrame('Button', side.combatButton, UIParent, 'SecureHandlerClickTemplate')
 bind:SetSize(1, 1)
 bind:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', offscreen, offscreen)
 bind:EnableMouse(false)
 bind:RegisterForClicks('AnyDown', 'AnyUp')
 bind:SetFrameRef('holder', holder)
 bind:SetAttribute('_onclick', combatHold)
 holder.bind = bind
 side.holder = holder
 local other = side.other.holder
 if other then holder:SetFrameRef('other', other); other:SetFrameRef('other', holder) end
 return holder
end

--- Out of combat: points a holder's buttons at `slots` and tells it which keys to
--- bind. Keys that are themselves a manual hold key (`holdKeys`) are left out so the
--- hold binding keeps working while the flyout is open.
---@param side table
---@param slots table     slots[1..8]
---@param holdKeys table  {[key] = true}
function binder.ArmHolder(side, slots, holdKeys)
 local holder = side.holder
 for i, key in ipairs(keys) do
  holder.actions[i]:SetAttribute('action', slots[i])
  holder:SetAttribute('key' .. i, not holdKeys[key] and key or nil)
 end
end
