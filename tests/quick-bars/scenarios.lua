-- scenarios.lua: scripted play sessions for gamepad-quick-bars. Each scenario
-- drives a fresh mock client (wow.lua) and records a trace plus snapshots.
-- Expect() lines are hard assertions about intended behaviour; everything else
-- is a recording that the golden files pin down.

-- Keys, by the names the addon binds.
local LT, RT = 'PADLTRIGGER', 'PADRTRIGGER'
local LB = 'PADLSHOULDER'
local A, X, UP = 'PAD1', 'PAD3', 'PADDUP'

-- Button names the addon creates.
local oocA = 'CLICK GamepadQuickBarsAction8:LeftButton'
local combatLeftA = 'CLICK GamepadQuickBarsCombatPageLTAction8:LeftButton'
local combatRightA = 'CLICK GamepadQuickBarsCombatPageRTAction8:LeftButton'

local function Boot(w)
 w:LoadAddon()
 w:Login()
end

-- Out of combat the gesture poll runs every ~12 ms.
local function DoubleTap(w, key)
 w:Press(key); w:Advance(60)
 w:Release(key); w:Advance(60)
 w:Press(key); w:Advance(60)
end

-- In combat the secure sampler ticks every 50 ms, so the taps are slower.
local function CombatDoubleTap(w, key)
 w:Press(key); w:Advance(80)
 w:Release(key); w:Advance(80)
 w:Press(key); w:Advance(120)
end

local function TapKey(w, key)
 w:Press(key); w:Advance(20)
 w:Release(key); w:Advance(20)
end

local scenarios = {}
local function Scenario(name, options, run)
 scenarios[#scenarios + 1] = {name = name, options = options, run = run}
end

Scenario('boot', {}, function(w)
 Boot(w)
 w:Snapshot('after login')
end)

Scenario('ooc_double_tap_left', {}, function(w)
 Boot(w)
 DoubleTap(w, LT)
 w:Snapshot('left flyout open')
 w:Expect(w:Resolve(A) == oocA, 'A is bound to the out-of-combat flyout button')
 TapKey(w, A)
 TapKey(w, UP)
 w:Release(LT); w:Advance(40)
 w:Snapshot('released')
 w:Expect(w:Resolve(A) == nil, 'A is back to native after release')
 DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == oocA, 'a second double tap opens it again')
 w:Release(LT); w:Advance(40)
end)

Scenario('ooc_double_tap_right', {}, function(w)
 Boot(w)
 DoubleTap(w, RT)
 w:Snapshot('right flyout open')
 w:Expect(w:Resolve(A) == oocA, 'A is bound while RT flyout is open')
 TapKey(w, A)
 w:Release(RT); w:Advance(40)
 w:Snapshot('released')
end)

Scenario('ooc_gesture_timing', {}, function(w)
 Boot(w)
 w:Press(LT); w:Advance(60); w:Release(LT); w:Advance(400); w:Press(LT); w:Advance(60)
 w:Expect(w:Resolve(A) == nil, 'second tap after the window does not open')
 w:Release(LT); w:Advance(400)
 w:Press(LT); w:Advance(400); w:Release(LT); w:Advance(20); w:Press(LT); w:Advance(60)
 w:Expect(w:Resolve(A) == nil, 'a long first press is not a tap')
 w:Release(LT); w:Advance(400)
 w:Press(LT); w:Advance(60); w:Release(LT); w:Advance(20); w:Press(RT); w:Advance(60)
 w:Expect(w:Resolve(A) == nil, 'tap LT then press RT does not open')
 w:Release(RT); w:Advance(400)
 w:Slash('tap 150')
 w:Press(LT); w:Advance(60); w:Release(LT); w:Advance(120); w:Press(LT); w:Advance(60)
 w:Expect(w:Resolve(A) == nil, 'shorter window (150 ms) rejects a 180 ms gap')
 w:Release(LT); w:Advance(400)
 w:Press(LT); w:Advance(40); w:Release(LT); w:Advance(40); w:Press(LT); w:Advance(60)
 w:Expect(w:Resolve(A) == oocA, 'shorter window accepts a quick double tap')
 w:Release(LT); w:Advance(40)
end)

Scenario('ooc_blockers', {}, function(w)
 Boot(w)
 w:Press(LB); DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == nil, 'holding LB blocks the flyout')
 w:Release(LT); w:Release(LB); w:Advance(100)

 w:Press(A); DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == nil, 'a flyout key already held blocks opening')
 w:Release(LT); w:Release(A); w:Advance(100)

 w.keyboardFocus = w.env.UIParent
 DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == nil, 'keyboard focus blocks the flyout')
 w:Release(LT); w.keyboardFocus = nil; w:Advance(100)

 w.coreBindingsOnly = false
 DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == nil, 'a pushed binding set (menu) blocks the flyout')
 w:Release(LT); w.coreBindingsOnly = true; w:Advance(100)

 w.env.SmartNavigation.shown = true
 DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == nil, 'SmartNavigation focus blocks the flyout')
 w:Release(LT); w.env.SmartNavigation.shown = false; w:Advance(100)

 w:SetPage(3)
 DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == nil, 'native page 3 blocks the flyout')
 w:Release(LT); w:Advance(100)
 w:SetPage(2)
 DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == oocA, 'native page 2 allows the flyout')
 w:Snapshot('open from page 2')
 w:Release(LT); w:Advance(100)
end)

Scenario('ooc_context_lost_while_open', {}, function(w)
 Boot(w)
 DoubleTap(w, LT)
 w:Press(RT); w:Advance(40)
 w:Expect(w:Resolve(A) == nil, 'pressing the other trigger closes the flyout')
 w:Release(RT); w:Advance(40)
 w:Expect(w:Resolve(A) == nil, 'stays closed until both triggers are released')
 w:Release(LT); w:Advance(40)

 DoubleTap(w, LT)
 w.coreBindingsOnly = false; w:Advance(40)
 w:Expect(w:Resolve(A) == nil, 'a menu opening closes the flyout')
 w.coreBindingsOnly = true; w:Advance(40)
 w:Expect(w:Resolve(A) == nil, 'menu closing does not reopen while the trigger is still held')
 w:Release(LT); w:Advance(40)

 DoubleTap(w, LT)
 w:SetPage(3); w:Advance(40)
 w:Expect(w:Resolve(A) == nil, 'paging away closes the flyout')
 w:Release(LT); w:SetPage(1); w:Advance(40)
 w:Snapshot('after context losses')
end)

Scenario('ooc_stance_bar', {}, function(w)
 Boot(w)
 w.stanceActive, w.stanceOverriding = true, true
 DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == oocA, 'a stance bar overriding LT still allows the flyout')
 w:Release(LT); w:Advance(40)
 w.stanceOverriding = false
 DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == nil, 'a stance bar that is not overriding LT blocks it')
 w:Release(LT); w:Advance(40)
end)

-- A stance/form bar overriding RT (warrior, druid) is MEDIUM strata at level 5 once
-- Blizzard reparents it, with button text overlays at level 501. In compact mode it
-- sits on the flyout's exact spot, so the flyout must draw above all of it or it is
-- opened but invisible.
Scenario('compact_stance_bar_rt', {compact = true}, function(w)
 local strataOrder = {BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5}
 local function DrawsAbove(a, b)
  local sa, sb = strataOrder[a:GetFrameStrata()], strataOrder[b:GetFrameStrata()]
  return sa > sb or (sa == sb and a:GetFrameLevel() > b:GetFrameLevel())
 end
 Boot(w)
 w.stanceActive, w.stanceOverriding, w.stanceTarget = true, true, 'rightBar'
 DoubleTap(w, RT)
 local d = w.env.GamepadQuickBarsDisplayRT
 w:Expect(w:Resolve(A) == oocA, 'a stance bar overriding RT still allows the flyout')
 w:Expect(d:IsVisible() and DrawsAbove(d, w.bars.stanceBar) and DrawsAbove(d, w.bars.stanceBar.textOverlay), 'compact: open flyout draws above the stance bar')
 w:Release(RT); w:Advance(40)
 w:EnterCombat(); w:Advance(300)
 CombatDoubleTap(w, RT)
 w:Expect(w:Resolve(A) == combatRightA, 'A is bound to the RT combat flyout')
 w:Expect(d:IsVisible() and DrawsAbove(d, w.bars.stanceBar) and DrawsAbove(d, w.bars.stanceBar.textOverlay), 'compact: combat flyout draws above the stance bar')
 w:Release(RT); w:Advance(120)
end)

-- Another owner holds a binding that beats ours on one key. The flyout opens
-- anyway; only that key keeps its other binding.
Scenario('ooc_binding_conflict', {}, function(w)
 Boot(w)
 w:StickyOverride('PAD2', 'SOMETHING_ELSE')
 DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == oocA, 'flyout opens despite one conflicting binding')
 w:Expect(w:Resolve('PAD2') == 'SOMETHING_ELSE', 'the conflicting key keeps its other binding')
 w:Snapshot('open with one conflict')
 w:Release(LT); w:Advance(40)
end)

Scenario('combat_double_tap', {}, function(w)
 Boot(w)
 w:EnterCombat(); w:Advance(300)
 w:Snapshot('in combat, idle')
 CombatDoubleTap(w, LT)
 w:Snapshot('left combat flyout open')
 w:Expect(w:Resolve(A) == combatLeftA, 'A is bound to the left combat holder')
 TapKey(w, A)
 TapKey(w, X)
 w:Release(LT); w:Advance(120)
 w:Expect(w:Resolve(A) == nil, 'combat flyout closes when LT is released')
 CombatDoubleTap(w, RT)
 w:Expect(w:Resolve(A) == combatRightA, 'A is bound to the right combat holder')
 w:Press(LT); w:Advance(60)
 w:Expect(w:Resolve(A) == nil, 'pressing the other trigger closes the combat flyout')
 w:Release(LT); w:Release(RT); w:Advance(120)
 w:LeaveCombat(); w:Advance(100)
 w:Snapshot('after combat')
end)

Scenario('combat_guard', {}, function(w)
 Boot(w)
 w:EnterCombat(); w:Advance(300)
 CombatDoubleTap(w, LT)
 w:Release(LT)
 w:Press(A)
 w:Expect(w:Resolve(A) == nil, 'guard drops the flyout when LT was let go before the sampler saw it')
 w:Release(A); w:Advance(120)
 w:Snapshot('after guard')
end)

Scenario('combat_starts_while_open', {}, function(w)
 Boot(w)
 DoubleTap(w, LT)
 w:EnterCombat(); w:Advance(100)
 w:Expect(w:Resolve(A) == nil, 'entering combat closes the out-of-combat flyout')
 w:Snapshot('combat started while open')
 w:Advance(300)
 w:Expect(w:Resolve(A) == nil, 'the still-held trigger does not reopen it')
 w:Release(LT); w:Advance(120)
 CombatDoubleTap(w, LT)
 w:Expect(w:Resolve(A) == combatLeftA, 'a fresh double tap opens the combat flyout')
 w:Release(LT); w:Advance(120)
end)

Scenario('combat_ctrl_modifier', {}, function(w)
 Boot(w)
 w:SetCVar('GamePadEmulateCtrl', LT)
 w:Advance(50)
 w:EnterCombat(); w:Advance(300)
 CombatDoubleTap(w, LT)
 w:Snapshot('ctrl-mapped LT flyout open')
 w:Expect(w:Resolve('CTRL-' .. A) == combatLeftA, 'CTRL-A is bound too')
 TapKey(w, A)
 w:Release(LT); w:Advance(120)
 w:LeaveCombat(); w:Advance(50)
 w:SetCVar('GamePadEmulateCtrl', 'NONE')
 w:Advance(50)
 w:Snapshot('modifier unmapped')
end)

-- Probes the edges of the secure tap window (280 ms default). The sampler ticks
-- about every 55 ms (the manager's float timer overshoots 50 ms), so presses
-- here are 80 ms: a press shorter than one tick can be missed entirely.
Scenario('combat_gesture_timing', {}, function(w)
 Boot(w)
 w:EnterCombat(); w:Advance(300)
 w:Press(LT); w:Advance(60); w:Release(LT); w:Advance(500); w:Press(LT); w:Advance(120)
 w:Expect(w:Resolve(A) == nil, 'second tap well after the window does not open')
 w:Release(LT); w:Advance(500)
 w:Press(LT); w:Advance(80); w:Release(LT); w:Advance(200); w:Press(LT); w:Advance(120)
 w:Expect(w:Resolve(A) == combatLeftA, 'second tap near the end of the window opens')
 w:Release(LT); w:Advance(500)
 w:Press(LT); w:Advance(500); w:Release(LT); w:Advance(40); w:Press(LT); w:Advance(120)
 w:Expect(w:Resolve(A) == nil, 'a long first press is not a tap')
 w:Release(LT); w:Advance(500)
 w:LeaveCombat(); w:Advance(50)
 w:Slash('tap 400')
 w:EnterCombat(); w:Advance(300)
 w:Press(LT); w:Advance(80); w:Release(LT); w:Advance(280); w:Press(LT); w:Advance(120)
 w:Expect(w:Resolve(A) == combatLeftA, 'a 400 ms window accepts a 360 ms press-to-press gap')
 w:Release(LT); w:Advance(200)
 w:Snapshot('after timing probes')
end)

-- The state driver flips to combat before the addon's PLAYER_REGEN_DISABLED
-- handler runs; the owner's secure snippet must drop the bindings by itself.
Scenario('combat_driver_before_event', {}, function(w)
 Boot(w)
 DoubleTap(w, LT)
 w:EnterCombatDriverFirst(); w:Advance(50)
 w:Expect(w:Resolve(A) == nil, 'owner drops its bindings when the combat state arrives first')
 w:Snapshot('combat via driver first')
 w:Release(LT); w:Advance(120)
end)

Scenario('combat_blocked_states', {}, function(w)
 Boot(w)
 w:EnterCombat(); w:Advance(300)
 w:SetCondition('vehicleui', true); w:Advance(100)
 CombatDoubleTap(w, LT)
 w:Expect(w:Resolve(A) == nil, 'no flyout in a vehicle')
 w:Release(LT); w:Advance(120)
 -- Known limitation (real client behaviour, from Blizzard's SecureStateDriver):
 -- after the state returns to 'combat' the manager's next tick is still up to
 -- 0.2 s away, so the sampler is blind that long; a tap inside it is missed.
 w:SetCondition('vehicleui', false); w:Advance(300)
 CombatDoubleTap(w, LT)
 w:Expect(w:Resolve(A) == combatLeftA, 'flyout works after leaving the vehicle')
 w:SetCondition('dead', true); w:Advance(100)
 w:Expect(w:Resolve(A) == nil, 'dying closes the combat flyout')
 w:Release(LT); w:Advance(120)
 w:Snapshot('dead in combat')
end)

Scenario('combat_no_gamepad_state', {noGamepadState = true}, function(w)
 Boot(w)
 w:EnterCombat(); w:Advance(300)
 CombatDoubleTap(w, LT)
 w:Expect(w:Resolve(A) == nil, 'no flyout when secure code cannot read the pad')
 w:Release(LT); w:Advance(120)
 w:Slash('status')
end)

Scenario('combat_no_trigger_index', {hiddenButtons = {PADLTRIGGER = true, PADRTRIGGER = true}}, function(w)
 Boot(w)
 w:Slash('status')
 w:Snapshot('triggers not resolvable')
end)

Scenario('combat_tap_disabled', {}, function(w)
 Boot(w)
 w:Slash('combat off')
 w:Snapshot('combat tap off')
 w:EnterCombat(); w:Advance(300)
 CombatDoubleTap(w, LT)
 w:Expect(w:Resolve(A) == nil, 'no combat flyout when combat tap is off')
 w:Release(LT); w:Advance(120)
 w:Slash('combat on')
 w:LeaveCombat(); w:Advance(50)
 w:Slash('combat on')
 w:Snapshot('combat tap back on')
end)

Scenario('combat_tap_window_change_in_combat', {}, function(w)
 Boot(w)
 w:EnterCombat(); w:Advance(300)
 w:Slash('tap 120')
 w:LeaveCombat(); w:Advance(100)
 w:Snapshot('window applied after combat')
end)

Scenario('slash_commands', {}, function(w)
 Boot(w)
 w:Slash('')
 w:Slash('tap 9999')
 w:Slash('tap 50')
 w:Slash('tap abc')
 w:Slash('tap 234')
 w:Slash('tap 236')
 w:Slash('show HELD')
 w:Slash('show bogus')
 w:Slash('opacity 2')
 w:Slash('opacity -1')
 w:Slash('opacity 0.35')
 w:Slash('scale 0.1')
 w:Slash('scale 1.25')
 w:Slash('combat maybe')
 w:Slash('reset')
 w:Slash('status')
 w:Slash('nonsense')
 w:Snapshot('after slash commands')
end)

Scenario('visibility_modes', {}, function(w)
 Boot(w)
 w:Snapshot('held (default), idle')
 DoubleTap(w, LT)
 w:Expect(w.env.GamepadQuickBarsDisplayLT:IsVisible(), 'held: shown while the flyout is held')
 w:Release(LT); w:Advance(40)
 w:Expect(not w.env.GamepadQuickBarsDisplayLT:IsVisible(), 'held: hidden again after release')
 w:Snapshot('held, after use')
 w:Slash('show afterUse')
 w:Slash('opacity 0.4')
 w:Snapshot('inactive opacity 0.4')
 w:SetPage(3); w:Advance(20)
 w:FireEvent('ACTIONBAR_SLOT_CHANGED', 0)
 w:Slash('show always')
 w:Snapshot('always on page 3')
 w:SetPage(1)
 w:Slash('show held')
 w:Snapshot('held, idle')
 DoubleTap(w, RT)
 w:Snapshot('held, RT open')
 w:Release(RT); w:Advance(40)
end)

-- Edit Mode as the real client runs it: Blizzard puts the native bar into edit
-- mode before the addon's hook runs. Both flyouts must still appear, be
-- draggable, save their position, and the gesture must stay off.
Scenario('edit_mode', {}, function(w)
 Boot(w)
 w:OpenEditMode()
 w:Snapshot('edit mode open')
 w:Expect(w.env.GamepadQuickBarsDisplayLT:IsVisible() and w.env.GamepadQuickBarsDisplayRT:IsVisible(), 'both flyouts are shown in Edit Mode')
 DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == nil, 'gesture is off in edit mode')
 w:Release(LT); w:Advance(40)
 w:DragFrame('GamepadQuickBarsDisplayLT', 400, 500)
 w:Expect(w.env.GamepadQuickBarsDB.positions.left ~= nil, 'dragging saves the LT position')
 w:CloseEditMode()
 w:Snapshot('edit mode closed after drag')
 w:Expect(not w.env.GamepadQuickBarsDisplayLT:IsVisible(), 'flyouts hide again after Edit Mode (held)')
 DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == oocA, 'gesture works again after Edit Mode')
 w:Release(LT); w:Advance(40)
 w:Slash('show always')
 w:Snapshot('moved display shown')
 w:Slash('reset')
 w:Snapshot('after reset')
end)

-- Held mode, and the action bar cannot be read when Edit Mode opens: the flyouts are
-- still built and shown so they can be placed.
Scenario('edit_mode_action_bar_unreadable', {}, function(w)
 Boot(w)
 w.env.GamepadMainActionBarFrame.shown = false
 w:OpenEditMode()
 w:Snapshot('edit mode open, native bar hidden')
 w:Expect(w.env.GamepadQuickBarsDisplayLT:IsVisible() and w.env.GamepadQuickBarsDisplayRT:IsVisible(), 'both flyouts are shown in Edit Mode without the action bar')
 w:CloseEditMode()
 w:Expect(not w.env.GamepadQuickBarsDisplayLT:IsVisible(), 'flyouts hide again after Edit Mode (held)')
end)

-- The open flyout follows the native "Enable Action Bar Scaling" setting: expanded
-- (40/38 px icons) while it is on, collapsed (32/30 px) while it is off. An idle
-- flyout in 'always' mode is collapsed, like an inactive native bar.
Scenario('action_bar_scaling', {}, function(w)
 Boot(w)
 DoubleTap(w, LT)
 local cells = w:Cells('GamepadQuickBarsDisplayLT')
 w:Expect(cells[1].width == 40 and cells[8].width == 38, 'open flyout is expanded while scaling is on')
 w:Snapshot('open, scaling on')
 w:Release(LT); w:Advance(40)
 w:Slash('show always')
 w:Expect(cells[1].width == 32 and cells[8].width == 30, 'idle flyout is collapsed')
 w.env.GamepadMainActionBarFrame.shouldExpand = false
 DoubleTap(w, LT)
 w:Expect(cells[1].width == 32 and cells[8].width == 30, 'open flyout stays collapsed while scaling is off')
 w:Release(LT); w:Advance(40)
end)

-- Compact mode: the flyout replaces the native action bar in place. It sits on the
-- action bar's spot (BottomCenteredAnchor at 800,120 in the mock, native scale 1.25),
-- with its center raised by contentOffsetY (7) so the icons land on the native
-- buttons. Idle flyouts stay hidden, even in 'always' mode and in Edit Mode.
Scenario('compact_layout', {compact = true, nativeBarScale = 1.25}, function(w)
 local function OnNativeActionBar(frame)
  local x, y = frame:GetCenter()
  local scale = frame:GetScale()
  return scale == 1.25 and math.abs(x * scale - 800) < .01 and math.abs(y * scale - (120 + 7 * 1.25)) < .01
 end
 Boot(w)
 w:Slash('show always')
 w:Expect(not w.env.GamepadQuickBarsDisplayLT:IsVisible() and not w.env.GamepadQuickBarsDisplayRT:IsVisible(), 'compact: idle flyouts are hidden in always mode')
 w:OpenEditMode()
 w:Expect(not w.env.GamepadQuickBarsDisplayLT:IsVisible() and not w.env.GamepadQuickBarsDisplayRT:IsVisible(), 'compact: flyouts are hidden in Edit Mode')
 w:CloseEditMode()
 -- Opening Edit Mode resets the gesture; it re-arms once a poll sees both triggers up.
 w:Advance(40)
 DoubleTap(w, LT)
 w:Snapshot('compact, LT open')
 w:Expect(w.env.GamepadQuickBarsDisplayLT:IsVisible() and OnNativeActionBar(w.env.GamepadQuickBarsDisplayLT), 'compact: open flyout sits on the native action bar at its scale')
 w:Expect(w:Resolve(A) == oocA, 'compact: A is bound to the flyout')
 w:Release(LT); w:Advance(40)
 w:Expect(not w.env.GamepadQuickBarsDisplayLT:IsVisible(), 'compact: hidden again after release')
 w:EnterCombat(); w:Advance(300)
 CombatDoubleTap(w, RT)
 w:Expect(w.env.GamepadQuickBarsDisplayRT:IsVisible() and OnNativeActionBar(w.env.GamepadQuickBarsDisplayRT), 'compact: combat flyout sits on the native action bar at its scale')
 w:Release(RT); w:Advance(120)
 w:LeaveCombat(); w:Advance(100)
 w.env.GamepadMainActionBarFrame.useCompactLayout = false
 DoubleTap(w, LT)
 w:Expect(w.env.GamepadQuickBarsDisplayLT:GetScale() == 1 and not OnNativeActionBar(w.env.GamepadQuickBarsDisplayLT), 'compact off: back to its own position and scale')
 w:Release(LT); w:Advance(40)
 w:Expect(w.env.GamepadQuickBarsDisplayLT:IsVisible(), 'compact off: always mode shows the idle flyout again')
end)

Scenario('edit_mode_in_combat', {}, function(w)
 Boot(w)
 w:OpenEditMode()
 w:EnterCombat(); w:Advance(50)
 w:CloseEditMode()
 w:Snapshot('edit mode closed in combat')
 w:LeaveCombat(); w:Advance(50)
 w:Snapshot('after combat')
end)

Scenario('action_updates', {}, function(w)
 Boot(w)
 w:Slash('show always')
 w:SetAction(305, {texture = 'icon-new', text = 'Hi', count = 3})
 w:SetAction(306, nil)
 w:FireEvent('ACTIONBAR_SLOT_CHANGED', 305)
 w:Snapshot('slots changed')
 w:EnterCombat(); w:Advance(300)
 w:SetAction(301, {texture = 'icon-combat', cooldown = 'cd-object'})
 w:FireEvent('ACTIONBAR_SLOT_CHANGED', 301)
 w:FireEvent('ACTIONBAR_UPDATE_COOLDOWN')
 w:Snapshot('combat cooldown update')
 w:LeaveCombat(); w:Advance(50)
 w:Snapshot('after combat')
end)

Scenario('icon_drag_and_tooltip', {}, function(w)
 Boot(w)
 w:Slash('show always')
 local name = 'GamepadQuickBarsDisplayLT'
 w:CellScript(name, 1, 'OnEnter')
 w:CellScript(name, 1, 'OnLeave')
 w.cursor = 'spell-fireball'
 w:CellScript(name, 6, 'OnReceiveDrag')
 w:CellScript(name, 2, 'OnDragStart', 'LeftButton')
 w.cursor = nil
 w:CellScript(name, 2, 'OnDragStart', 'LeftButton')
 w.clientSettings.lockActionBars = true
 w:CellScript(name, 3, 'OnDragStart', 'LeftButton')
 w.modifiedClick = true
 w:CellScript(name, 3, 'OnDragStart', 'LeftButton')
 w:Snapshot('after drag and drop')
 w.cursor = nil
 w:EnterCombat(); w:Advance(50)
 w.cursor = 'spell-frostbolt'
 w:CellScript(name, 4, 'OnReceiveDrag')
 w:LeaveCombat(); w:Advance(50)
end)

Scenario('interface_style_toggle', {}, function(w)
 Boot(w)
 w:Slash('show always')
 w:SetCVar('InputDeviceInterfaceStyle', '0')
 w:Advance(50)
 DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == nil, 'no flyout without the gamepad interface')
 w:Release(LT); w:Advance(40)
 w:Snapshot('gamepad interface off')
 w:SetCVar('InputDeviceInterfaceStyle', '1')
 w:Advance(50)
 DoubleTap(w, LT)
 w:Expect(w:Resolve(A) == oocA, 'flyout back with the gamepad interface')
 w:Release(LT); w:Advance(40)
 w:Snapshot('gamepad interface on')
end)

Scenario('saved_placement', {db = {scale = 1.5, positions = {left = {x = 0.1, y = 0.9}, right = {x = 2, y = -1}}, visibility = 'always'}}, function(w)
 Boot(w)
 w:Snapshot('saved positions and scale')
 w.env.UIParent.width, w.env.UIParent.height = 1024, 768
 w:FireEvent('DISPLAY_SIZE_CHANGED')
 w:Snapshot('after resize')
end)

Scenario('saved_garbage', {db = {tapWindow = 'fast', visibility = 'sometimes', positions = 5, combatTap = false}}, function(w)
 Boot(w)
 w:Slash('status')
 w:Snapshot('garbage db repaired')
end)

Scenario('zoning_resets_gesture', {}, function(w)
 Boot(w)
 w:Press(LT); w:Advance(60); w:Release(LT); w:Advance(20)
 w:FireEvent('PLAYER_ENTERING_WORLD', false, true)
 w:Press(LT); w:Advance(60)
 w:Expect(w:Resolve(A) == nil, 'zoning between taps cancels the double tap')
 w:Release(LT); w:Advance(40)
end)

-- The Options > AddOns page. Each control writes the same saved value /quickbars
-- does and re-applies it the same way. A change made in combat is stored at once
-- and reaches the secure double-tap setup when combat ends.
Scenario('options_page', {}, function(w)
 Boot(w)
 local page = w.optionsPage
 w:Expect(page and page.registered and page.name == 'Gamepad Quick Bars', 'the page is registered under Options > AddOns')
 local kinds = {}
 for _, control in ipairs(page and page.controls or {}) do kinds[#kinds + 1] = control.kind end
 w:Expect(table.concat(kinds, ',') == 'slider,dropdown,checkbox,slider,slider,button', 'controls: tap, show, combat, opacity, size, reset')
 w:Expect(w:GetOption('TAP_WINDOW') == 280 and w:GetOption('VISIBILITY') == 'held' and w:GetOption('COMBAT_TAP') == true
  and w:GetOption('OPACITY') == 1 and w:GetOption('SCALE') == 1, 'the page shows the defaults')
 local values = {}
 for _, option in ipairs(page.controls[2].options()) do values[#values + 1] = option.value end
 w:Expect(table.concat(values, ',') == 'held,always', 'the show dropdown offers held and always')

 w:SetOption('TAP_WINDOW', 333)
 w:Expect(w:GetOption('TAP_WINDOW') == 330 and w.env.GamepadQuickBarsCombatTap:GetAttribute('tap-window') == 330, 'tap speed is rounded to 10 ms and handed to the combat sampler')
 w:SetOption('TAP_WINDOW', 9999)
 w:Expect(w:GetOption('TAP_WINDOW') == 400, 'tap speed is clamped to 400 ms')
 w:SetOption('TAP_WINDOW', 280)

 w:SetOption('VISIBILITY', 'always')
 w:Expect(w.env.GamepadQuickBarsDisplayLT:IsVisible() and w.env.GamepadQuickBarsDisplayRT:IsVisible(), 'always shows both extra bars')
 w:SetOption('OPACITY', .4)
 w:Expect(math.abs(w.env.GamepadQuickBarsDisplayLT:GetAlpha() - .4) < 1e-9, 'idle opacity applies to a shown, idle extra bar')
 w:SetOption('SCALE', 1.27)
 w:Expect(math.abs(w:GetOption('SCALE') - 1.25) < 1e-9 and math.abs(w.env.GamepadQuickBarsDisplayLT:GetScale() - 1.25) < 1e-9, 'size snaps to 5% steps and resizes the extra bars')
 w:Snapshot('always, 40% idle, 125%')

 w:OpenEditMode()
 w:DragFrame('GamepadQuickBarsDisplayLT', 400, 500)
 w:CloseEditMode()
 w:Expect(w.env.GamepadQuickBarsDB.positions.left ~= nil, 'dragging in Edit Mode saved a position')
 w:ClickOption('Reset positions')
 w:Expect(next(w.env.GamepadQuickBarsDB.positions) == nil, 'reset positions forgets saved positions')

 w:SetOption('VISIBILITY', 'held')
 w:Expect(not w.env.GamepadQuickBarsDisplayLT:IsVisible(), 'held hides the idle extra bars again')

 w:EnterCombat(); w:Advance(300)
 w:SetOption('COMBAT_TAP', false)
 w:Expect(w:GetOption('COMBAT_TAP') == false, 'turning combat double tap off in combat is stored right away')
 CombatDoubleTap(w, RT)
 w:Expect(w:Resolve(A) == combatRightA, 'it keeps working until combat ends')
 w:Release(RT); w:Advance(120)
 w:LeaveCombat(); w:Advance(100)
 w:EnterCombat(); w:Advance(300)
 CombatDoubleTap(w, RT)
 w:Expect(w:Resolve(A) == nil, 'off from the next combat on')
 w:Release(RT); w:Advance(120)
 w:LeaveCombat(); w:Advance(100)
 w:SetOption('COMBAT_TAP', true)
 w:EnterCombat(); w:Advance(300)
 CombatDoubleTap(w, RT)
 w:Expect(w:Resolve(A) == combatRightA, 'turned back on out of combat, it works in the next combat')
 w:Release(RT); w:Advance(120)
end)

return scenarios
