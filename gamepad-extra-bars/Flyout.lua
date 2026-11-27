local _, ns = ...

-- Flyout.lua: the feature itself. Double-tap LT or RT and hold the second press to
-- temporarily bind the dpad and face buttons to that trigger's Page 3 slots, with a
-- small display of the eight icons.
--
-- This file wires the earlier modules together. It owns:
--   * the visibility rules for the displays (RefreshDisplay),
--   * opening/closing the out-of-combat flyout (Open/Close),
--   * arming the in-combat path while it is still allowed (PrepareCombatBindings),
--   * events, Edit Mode unlock, /extrabars status, and the ns.flyout API.
--
-- Why two input paths: addons may not change bindings in combat, so
--   * out of combat, Gesture.lua's OnUpdate poll detects the double tap and Open
--     applies override bindings on Binder.lua's owner frame;
--   * in combat, the bindings are pre-wired on Binder.lua's per-side holders, whose
--     restricted snippets bind the keys themselves. They are triggered either by
--     the sampler in CombatTap.lua or by the manual "Hold ... in combat" keybinding.
--
-- It also fills in the hook slots of earlier modules: display.onMoved,
-- binder.onHolderShown and gesture.host.

local safe, native, settings, state = ns.Safe, ns.native, ns.settings, ns.state
local display, binder, gesture, combatTap = ns.display, ns.binder, ns.gesture, ns.combatTap
local sideList, keys = ns.sideList, ns.keys

--- Which side's flyout currently owns the input, or nil. In combat that is the
--- holder that is shown; out of combat it is state.active.
---@return table|nil side
local function ActiveSide()
 if InCombatLockdown() then
  for _, side in ipairs(sideList) do
   if side.holder and side.holder:IsShown() then return side end
  end
 elseif state.active and binder.OwnerShown() then
  return state.active
 end
end

--- Decides whether a side's display should be visible. It shows when Edit Mode is
--- unlocked, when it is the active flyout, in 'always' mode, or in 'afterUse' mode once
--- it has been used. Except for those first three cases, the native bar must also be
--- on page 1/2.
---@param side table
---@param isActive boolean
---@param prepare boolean  the caller needs the native page even if the display stays hidden
---@return table|nil page  native page unit, nil if the native bar is unavailable
---@return boolean show
local function ResolveVisibility(side, isActive, prepare)
 local mode = settings.Visibility()
 local always = state.unlocked or isActive or mode == 'always'
 local show = always or (mode == 'afterUse' and side.revealed)
 local page, current
 -- While unlocked the native bar is in Blizzard's edit mode; still read its bank.
 if (show or prepare) and native.Ready() then page, current = native.Page(state.unlocked) end
 show = page and show and (always or ns.IsFlyoutSourcePage(current))
 return page, show and true or false
end

--- Central "make this side's display match reality" function. Decides whether the
--- display should be visible (Edit Mode, active, 'always', or 'afterUse' after use,
--- and the native bar is on page 1/2), builds it if needed, positions and paints it.
--- In combat it can only show/hide and restyle; it never touches action contents.
---@param side table
---@param force boolean|nil   re-read the bank and repaint even if nothing looks changed
---@param prepare boolean|nil build the display even if hidden (so combat holders have one)
local function RefreshDisplay(side, force, prepare)
 local d = side.display
 local holder = side.holder
 prepare = prepare or (holder and holder:GetAttribute('ready'))
 local opacity = settings.Opacity()
 local isActive = ActiveSide() == side
 local page, show = ResolveVisibility(side, isActive, prepare)
 if not page or (not show and not prepare) then
  display.Hide(d, opacity)
  return
 end
 if InCombatLockdown() then
  display.RestyleInCombat(d, show, isActive, opacity, combatTap.Owns(side))
  return
 end
 -- Rebuild contents when the display is new, about to appear, or the caller insists.
 local rebuild = not d or force or (show and not d.frame:IsShown())
 if rebuild then
  d = display.Load(side, page)
  if not d then return end
 end
 display.Place(side)
 if rebuild then
  display.Paint(d)
  display.RefreshActions(d)
 end
 display.UpdateFocus(d, isActive, opacity)
 if d.frame:IsShown() ~= show then d.frame:SetShown(show) end
end

local function RefreshDisplays(force)
 for _, side in ipairs(sideList) do RefreshDisplay(side, force) end
end

-- After a drag in Edit Mode: re-place and repaint the moved flyout.
display.onMoved = function(side) RefreshDisplay(side, true) end

-- A combat holder opened or closed: keep the display and native highlight in step.
binder.onHolderShown = function(side, shown)
 local d = side.display
 if shown then
  side.revealed = true
  if d then display.RefreshActions(d, true) end
  native.SetFocusHidden(native.Page())
 else
  native.SetFocusHidden()
 end
 RefreshDisplay(side)
 if not shown and d and ActiveSide() ~= side then
  display.UpdateFocus(d, false, settings.Opacity())
 end
end

--- Out of combat, point the combat holders at the current Page 3 slots and arm the
--- CombatTap sampler. Re-run whenever bindings, settings or the bank layout change,
--- because none of this can be edited once combat starts. A holder is only built when
--- its side has a manual hold key bound or combat double-tap is enabled.
local function PrepareCombatBindings()
 if InCombatLockdown() then return end
 local page = native.Ready() and native.Page()
 local bound, holdKeys = {}, {}
 for _, side in ipairs(sideList) do
  local first, second
  if GetBindingKey then first, second = GetBindingKey(side.combatBinding) end
  if safe(first) and type(first) == 'string' and first ~= '' then
   bound[side] = true
   holdKeys[first:match('[^-]+$') or first] = true
  end
  if safe(second) and type(second) == 'string' and second ~= '' then
   bound[side] = true
   holdKeys[second:match('[^-]+$') or second] = true
  end
 end
 local tap = combatTap.Enabled()
 for _, side in ipairs(sideList) do
  local holder = side.holder
  local _, slots
  if page and (bound[side] or tap) then _, slots = native.ReadBank(page, side.bank, #keys, ns.actionPage) end
  if slots then
   holder = holder or binder.CreateHolder(side)
   RefreshDisplay(side, not side.display, true)
   binder.ArmHolder(side, slots, holdKeys)
  end
  if holder then holder:SetAttribute('ready', slots ~= nil and side.display ~= nil) end
 end
 combatTap.Prepare(settings.TapWindow())
end

--- Closes the out-of-combat flyout: clears override bindings, hides the owner, restores the native highlight.
local function Close()
 local side = state.active
 if not side then return end
 if not InCombatLockdown() then binder.HideOwner() end
 state.active = nil
 native.SetFocusHidden()
 RefreshDisplay(side)
end

--- Opens the out-of-combat flyout for `side`: checks nothing is already held, points
--- the owner's buttons at the Page 3 slots, shows the display and installs override
--- bindings, closing again if any of them did not take effect.
local function Open(side, page)
 if not native.BankMatches(page, side.bank) then return end
 for _, key in ipairs(keys) do
  if IsKeyDown then
   local down = IsKeyDown(key)
   if not safe(down) or down then return end
  end
 end
 local _, slots = native.ReadBank(page, side.bank, #keys, ns.actionPage)
 if not slots then return end
 state.active = side
 binder.ShowOwner(side, slots)
 RefreshDisplay(side, true)
 if not binder.BindOwner() then Close() return end
 side.revealed = true
 native.SetFocusHidden(page)
end

gesture.host = {Open = Open, Close = Close, ActiveSide = ActiveSide}

-- Single frame used for both the OnUpdate poll and the event handler below.
local events = CreateFrame('Frame')
--- Runs the gesture poll only while the native gamepad UI is active; turning it off also resets the gesture.
local function RefreshPolling()
 local enabled = native.Ready()
 events:SetScript('OnUpdate', enabled and gesture.Update or nil)
 if not enabled then gesture.Abandon(); Close() end
end

--- Re-reads icon contents for every visible display. Out of combat it also refreshes
--- hidden ones so they are right when next shown. Cooldowns are all that is refreshed in combat.
local function RefreshAllActions(cooldownsOnly)
 for _, side in ipairs(sideList) do
  local d = side.display
  if d and (d.frame:IsShown() or (not cooldownsOnly and not InCombatLockdown())) then
   display.RefreshActions(d, cooldownsOnly)
  end
 end
end

--- Rebuilds everything from the current native state: polling on/off, displays, and
--- combat holders. With `resetGesture` it also abandons any in-progress double tap and
--- closes the flyout (used when input context is lost: combat starts, zoning).
local function FullRefresh(resetGesture)
 if resetGesture then gesture.Abandon(); Close() end
 RefreshPolling()
 RefreshDisplays(true)
 PrepareCombatBindings()
end

-- One handler per event. Registering from this table keeps "events we listen to" and
-- "what we do about them" from drifting apart.
local eventHandlers = {
 -- Action contents changed.
 ACTIONBAR_SLOT_CHANGED = function() RefreshAllActions(false) end,
 UPDATE_MACROS = function() RefreshAllActions(false) end,
 ACTIONBAR_UPDATE_COOLDOWN = function() RefreshAllActions(true) end,
 -- The hold keybinding may have changed; re-wire the combat holders.
 UPDATE_BINDINGS = PrepareCombatBindings,
 -- Input context was lost or re-established: drop the gesture, then refresh everything.
 PLAYER_REGEN_DISABLED = function() FullRefresh(true) end,
 PLAYER_ENTERING_WORLD = function() FullRefresh(true) end,
 -- Something about the environment changed: refresh everything, keep the gesture.
 PLAYER_LOGIN = function() FullRefresh(false) end,
 PLAYER_REGEN_ENABLED = function() FullRefresh(false) end,
 GAME_PAD_ACTIVE_CHANGED = function() FullRefresh(false) end,
 DISPLAY_SIZE_CHANGED = function() FullRefresh(false) end,
 UI_SCALE_CHANGED = function() FullRefresh(false) end,
}
for event in pairs(eventHandlers) do events:RegisterEvent(event) end
events:RegisterEvent('CVAR_UPDATE')

-- CVAR_UPDATE fires for every CVar, so it is filtered here instead of in the table:
-- an emulated-modifier CVar changes the key spelling the holders bind, and the input
-- device style decides whether the native gamepad UI is active at all.
events:SetScript('OnEvent', function(_, event, cvarName)
 if event == 'CVAR_UPDATE' then
  if combatTap.IsModifierCVar(cvarName) then
   PrepareCombatBindings()
  elseif cvarName == 'InputDeviceInterfaceStyle' then
   FullRefresh(false)
  end
  return
 end
 local handler = eventHandlers[event]
 if handler then handler() end
end)

-- Edit Mode drives unlock: opening it lets the flyouts be dragged, closing it
-- locks them. Edit Mode cannot open in combat; if it closes in combat, the
-- PLAYER_REGEN_ENABLED refresh finishes the lock. Blizzard's Edit Mode has already
-- put the native bar into edit mode when this runs; ResolveVisibility reads the
-- bank anyway while unlocked, and the gesture stays off (Gesture.lua's Context).
---@param value boolean|nil  true while Edit Mode is open
local function SetUnlocked(value)
 value = value and true or false
 if value == state.unlocked then return end
 if value and (InCombatLockdown() or not native.Ready()) then return end
 state.unlocked = value
 if InCombatLockdown() then return end
 if value then
  gesture.Abandon()
  Close()
 end
 RefreshDisplays(true)
 if value and not (ns.sides.left.display and ns.sides.right.display) then
  state.unlocked = false
  RefreshDisplays(true)
 end
end

native.HookEditMode(function() SetUnlocked(true) end, function() SetUnlocked(false) end)

--- /extrabars status: prints settings, native UI state, and each side's combat holder and sampler status.
local function Status()
 ns.Print(('Double-tap window %d ms, visibility %s, scale %.2f, inactive opacity %.2f'):format(settings.TapWindow(), settings.Visibility(), settings.Scale(), settings.Opacity()))
 local active = ActiveSide()
 ns.Print('Native gamepad UI ' .. (native.Ready() and 'ready' or 'not active') .. '; active flyout: ' .. (active and active.name or 'none'))
 for _, side in ipairs(sideList) do
  local holder = side.holder
  local key = GetBindingKey and GetBindingKey(side.combatBinding)
  ns.Print(side.label .. ': combat holder ' .. (holder and holder:GetAttribute('ready') and 'ready' or 'not ready')
   .. (safe(key) and type(key) == 'string' and key ~= '' and (', hold binding ' .. key) or ''))
 end
 combatTap.Status()
end

-- What Slash.lua calls.
ns.flyout = {
 refreshAll = RefreshDisplays,
 prepareCombat = PrepareCombatBindings,
 status = Status,
}
