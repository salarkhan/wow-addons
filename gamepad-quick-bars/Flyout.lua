local _, ns = ...

-- Flyout.lua: the feature itself. Double-tap LT or RT and hold the second press to
-- temporarily bind the dpad and face buttons to that trigger's Page 3 slots, with a
-- small display of the eight icons.
--
-- This file wires the earlier modules together. It owns:
--   * the visibility rules for the displays (RefreshDisplay),
--   * opening/closing the out-of-combat flyout (Open/Close),
--   * arming the in-combat path while it is still allowed (PrepareCombatBindings),
--   * events, Edit Mode unlock, /quickbars status, and the ns.flyout API.
--
-- Why two input paths: addons may not change bindings in combat, so
--   * out of combat, Gesture.lua's OnUpdate poll detects the double tap and Open
--     applies override bindings on Binder.lua's owner frame;
--   * in combat, the bindings are pre-wired on Binder.lua's per-side holders, whose
--     restricted snippets bind the keys themselves, triggered by the sampler in
--     CombatTap.lua.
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

--- Decides whether a side's display should be visible: while Edit Mode is unlocked,
--- while it is the active flyout, or always in 'always' mode. Outside Edit Mode it
--- also needs the native bar to be readable; in Edit Mode it is shown regardless,
--- because placing it does not depend on the action bar.
---
--- In the native bar's compact mode it shows only while active: it sits on the
--- native bar's spot, so an idle one would cover the bar, and there is nothing to
--- place in Edit Mode.
---@param side table
---@param isActive boolean
---@param prepare boolean  the caller needs the native page even if the display stays hidden
---@return table|nil page  native page unit, nil if the native bar is unavailable
---@return boolean show
local function ResolveVisibility(side, isActive, prepare)
 local show = isActive or (not native.CompactEnabled() and (state.unlocked or settings.Visibility() == 'always'))
 local page
 -- While unlocked the native bar is in Blizzard's edit mode; still read its action bar.
 if (show or prepare) and native.Ready() then page = native.Page(state.unlocked) end
 show = (page or state.unlocked) and show
 return page, show and true or false
end

--- Central "make this side's display match reality" function. Decides whether the
--- display should be visible (see ResolveVisibility), builds it if needed, positions
--- and paints it.
--- In combat it only shows/hides and restyles, and leaves contents and position as
--- they were. (The displays are plain frames, so that is this addon's own choice, not
--- a combat lockdown rule.)
---@param side table
---@param force boolean|nil   re-read the action bar and repaint even if nothing looks changed
---@param prepare boolean|nil build the display even if hidden (so combat holders have one)
local function RefreshDisplay(side, force, prepare)
 local d = side.display
 local holder = side.holder
 prepare = prepare or (holder and holder:GetAttribute('ready'))
 local opacity = settings.Opacity()
 local isActive = ActiveSide() == side
 local page, show = ResolveVisibility(side, isActive, prepare)
 local editing = state.unlocked and show
 if (not page and not editing) or (not show and not prepare) then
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
  d = display.Load(side, page, editing)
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
  if d then display.RefreshActions(d, true) end
  native.SetFocusHidden(native.Page())
 else
  native.SetFocusHidden()
 end
 RefreshDisplay(side)
end

--- Out of combat, point the combat holders at the current Page 3 slots and arm the
--- CombatTap sampler. None of this can be edited once combat starts, so it re-runs on
--- login, zoning, combat start and end, screen size/scale changes, the modifier and
--- interface style CVars, and settings changes. Holders are only built while combat
--- double-tap is enabled.
local function PrepareCombatBindings()
 if InCombatLockdown() then return end
 local page = native.Ready() and native.Page()
 local tap = settings.CombatTap()
 for _, side in ipairs(sideList) do
  local holder = side.holder
  local _, slots
  if page and tap then _, slots = native.ReadActionBar(page, side.actionBar, #keys, ns.actionPage) end
  if slots then
   holder = holder or binder.CreateHolder(side)
   RefreshDisplay(side, not side.display, true)
   binder.ArmHolder(side, slots)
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
--- bindings.
local function Open(side, page)
 if not native.ActionBarMatches(page, side.actionBar) then return end
 for _, key in ipairs(keys) do
  local down = IsKeyDown(key)
  if not safe(down) or down then return end
 end
 local _, slots = native.ReadActionBar(page, side.actionBar, #keys, ns.actionPage)
 if not slots then return end
 state.active = side
 binder.ShowOwner(side, slots)
 RefreshDisplay(side, true)
 binder.BindOwner(side)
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
  elseif type(cvarName) == 'string' and cvarName:lower() == 'inputdeviceinterfacestyle' then
   FullRefresh(false)
  end
  return
 end
 local handler = eventHandlers[event]
 if handler then handler() end
end)

-- Edit Mode drives unlock: opening it lets the flyouts be dragged, closing it
-- locks them. Edit Mode cannot open in combat; if it closes in combat, the displays
-- are restyled right away (RefreshDisplay's combat branch) so the Edit Mode box and
-- label don't linger until combat ends. Blizzard's Edit Mode has already
-- put the native bar into edit mode when this runs; ResolveVisibility reads the
-- action bar anyway while unlocked, and the gesture stays off (Gesture.lua's Context).
---@param value boolean|nil  true while Edit Mode is open
local function SetUnlocked(value)
 value = value and true or false
 if value == state.unlocked then return end
 if value and (InCombatLockdown() or not native.Ready()) then return end
 state.unlocked = value
 if value then
  gesture.Abandon()
  Close()
 end
 RefreshDisplays(true)
end

native.HookEditMode(function() SetUnlocked(true) end, function() SetUnlocked(false) end)

--- /quickbars status: prints settings, native UI state, and each side's combat holder and sampler status.
local function Status()
 ns.Print(('Double-tap window %d ms, visibility %s, scale %.2f, inactive opacity %.2f'):format(settings.TapWindow(), settings.Visibility(), settings.Scale(), settings.Opacity()))
 local active = ActiveSide()
 ns.Print('Native gamepad UI ' .. (native.Ready() and 'ready' or 'not active') .. '; active flyout: ' .. (active and active.name or 'none') .. (native.CompactEnabled() and '; compact layout' or ''))
 for _, side in ipairs(sideList) do
  local holder = side.holder
  ns.Print(side.label .. ': combat holder ' .. (holder and holder:GetAttribute('ready') and 'ready' or 'not ready'))
 end
 combatTap.Status()
end

-- What Slash.lua calls.
ns.flyout = {
 refreshAll = RefreshDisplays,
 prepareCombat = PrepareCombatBindings,
 status = Status,
}
