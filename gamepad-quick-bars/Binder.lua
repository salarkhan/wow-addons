local _, ns = ...

-- Binder.lua: the secure frames that carry the flyout's key bindings.
--
-- Background for readers new to WoW addons: code from addons is "tainted"
-- (untrusted). While InCombatLockdown() is true, the game blocks tainted code from
-- protected actions: changing bindings, and showing, moving or setting attributes on
-- secure frames. Secure templates can run "restricted snippets", small Lua strings
-- executed in a sandbox the game trusts. A snippet started by something secure (a key
-- click, a state driver) may change bindings even in combat. That is why the combat
-- path lives in strings.
--
-- Because bindings can't change from addon code in combat, there are two kinds of
-- frames:
--
--   owner    one secure frame for both sides that carries override bindings OUT of
--            combat. Gesture.lua/Flyout.lua open it from normal code; it clears its
--            bindings and hides itself the moment combat starts.
--   holder   one secure frame per side (side.holder) that carries the bindings IN
--            combat. Its restricted snippets (strings below) bind the keys and show
--            the holder; showing is what means "open". They are triggered by the
--            sampler in CombatTap.lua.
--
-- Each kind clicks its own eight SecureActionButtons; button i fires the Page 3
-- slot behind ns.keys[i].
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
--                  (plus its modifier-prefixed spelling, see ns.TriggerPrefixes) to the
--                  holder's action buttons and show it. Showing is what means "open".
local combatRelease = [[
 if self:IsShown() then
  self:ClearBindings()
  self:Hide()
 end
]]
local combatOpen = [[
 if self:IsShown() or not self:GetAttribute('ready') or self:GetAttribute('state-combat') ~= 'combat' then return end
 local other = self:GetFrameRef('other')
 if other and other:IsShown() then return end
 for i = 1, 8 do
  local key = self:GetAttribute('key' .. i)
  if key then
   local target = self:GetAttribute('button' .. i)
   self:SetBindingClick(true, key, target, 'LeftButton')
   local prefix = self:GetAttribute('tap-prefix')
   if prefix and prefix ~= '' then self:SetBindingClick(true, prefix .. key, target, 'LeftButton') end
  end
 end
 self:Show()
]]

--- Builds the out-of-combat owner frame and its eight secure action buttons
--- (created once, on first open). It clears its bindings and hides on entering combat.
local function CreateOwner()
 owner = CreateFrame('Frame', 'GamepadQuickBarsOwner', UIParent, 'SecureHandlerStateTemplate')
 owner:Hide()
 owner:SetSize(layout.width, layout.height)
 -- RegisterStateDriver asks Blizzard's SecureStateDriverManager to evaluate the macro
 -- condition ('[cond] value; ...') about every 0.2 s and write the result to the
 -- attribute 'state-combat'. SecureHandlerStateTemplate then runs the snippet in
 -- '_onstate-combat' securely, with `newstate` set to that value.
 owner:SetAttribute('_onstate-combat', [[
  if newstate == 'combat' then self:ClearBindings(); self:Hide() end
 ]])
 RegisterStateDriver(owner, 'combat', '[combat] combat; peaceful')
 for i, icon in ipairs(layout.icons) do
  local button = CreateFrame('Button', 'GamepadQuickBarsAction' .. i, owner, 'SecureActionButtonTemplate')
  buttons[i] = button
  button:SetSize(32, 32)
  button:SetPoint('CENTER', owner, 'CENTER', icon.x, icon.y + layout.contentOffsetY)
  -- useOnKeyDown fires the action on key down, like the native gamepad buttons.
  -- AnyUp stays registered so press-and-hold spells get their release.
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

--- Installs the owner's override bindings for the eight keys of `side`'s flyout.
--- SetOverrideBindingClick(owner, true, key, name) makes `key` click button `name`, on
--- top of the player's own bindings, until ClearOverrideBindings(owner). `true` means
--- priority: it beats non-priority overrides. If the trigger is mapped to an emulated
--- modifier, presses arrive as e.g. "CTRL-PAD1", so that spelling is bound too (the
--- combat holders do the same).
---@param side table
function binder.BindOwner(side)
 local left, right = ns.TriggerPrefixes()
 local prefix = side.name == 'left' and left or right
 for i, key in ipairs(keys) do
  local name = buttons[i]:GetName()
  SetOverrideBindingClick(owner, true, key, name, 'LeftButton')
  if prefix ~= '' then SetOverrideBindingClick(owner, true, prefix .. key, name, 'LeftButton') end
 end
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

--- Builds the secure holder for a side and the eight secure action buttons it
--- clicks. Links the two holders to each other so only one can be open at a time.
--- Its OnShow/OnHide report to binder.onHolderShown.
---@param side table
---@return table holder
function binder.CreateHolder(side)
 local holder = CreateFrame('Frame', side.framePrefix .. 'Owner', UIParent, 'SecureHandlerStateTemplate')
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
  local button = CreateFrame('Button', side.framePrefix .. 'Action' .. i, holder, 'SecureActionButtonTemplate')
  button:SetAllPoints(holder)
  button:RegisterForClicks('AnyDown', 'AnyUp')
  button:SetAttribute('type', 'action')
  button:SetAttribute('actionpage', 1)
  button:SetAttribute('useOnKeyDown', true)
  button:EnableMouse(false)
  holder.actions[i] = button
  holder:SetAttribute('button' .. i, button:GetName())
 end
 side.holder = holder
 local other = side.other.holder
 if other then holder:SetFrameRef('other', other); other:SetFrameRef('other', holder) end
 return holder
end

--- Out of combat: points a holder's buttons at `slots` and tells it which keys to bind.
---@param side table
---@param slots table  slots[1..8]
function binder.ArmHolder(side, slots)
 local holder = side.holder
 for i, key in ipairs(keys) do
  holder.actions[i]:SetAttribute('action', slots[i])
  holder:SetAttribute('key' .. i, key)
 end
end
