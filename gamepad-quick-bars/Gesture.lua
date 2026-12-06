local _, ns = ...

-- Gesture.lua: the out-of-combat double-tap state machine, run from OnUpdate
-- (throttled to ~12 ms).
--
-- Twin of the secure `sample` snippet in CombatTap.lua. The two cannot share code
-- (one is normal addon code, the other runs in the restricted environment), and
-- they are not identical:
--   * this one measures time in seconds from GetTime(); the secure one counts
--     state driver clock ticks (~50 ms each, plus extra ticks on the events listed
--     in SecureStateDriver.lua) and only counts down on clock ticks;
--   * this one stops on both triggers held, a shoulder button, keyboard focus, a
--     menu (native.UIBlocked) or the wrong native page/action bar; the secure one only
--     knows "opposite trigger or a shoulder button is down", because the
--     restricted environment cannot see native UI state. So in combat a double tap
--     opens Page 3 even if the native bar was paged to 3 or 4 mid-fight.
-- Change one, check the other.
--
-- Each tick it reads whether LT/RT are down. A "tap" is a press-and-release within
-- the tap window, remembered in tapped/tappedAt. A second press whose start falls
-- within the window measured from the FIRST press's start is a double tap and calls
-- host.Open. While open, it closes as soon as the trigger is released or context is
-- lost. In combat it does nothing but keep the native highlight in step, since the
-- secure holders handle input there.
--
-- Public API (ns.gesture): Update (the OnUpdate handler), Abandon, and the hook
-- slot `host` = {Open(side, page), Close(), ActiveSide()} filled in by Flyout.lua.

local gesture = {}
ns.gesture = gesture
local safe, native, settings, state, sides = ns.Safe, ns.native, ns.settings, ns.state, ns.sides

-- Hook slot, filled in by Flyout.lua.
gesture.host = nil

-- Seconds between runs of the gesture poll.
local gestureInterval = .012
-- pressed, pressedAt    side whose trigger is currently down, and GetTime() it went down
-- tapped, tappedAt      side that was just tapped once (waiting for the second tap),
--                       and when that first press started
local pressed, pressedAt, tapped, tappedAt
-- True means "ignore triggers until both are released". Set whenever input context
-- is lost (menu opened, combat, both triggers down) so a trigger that is already held
-- cannot be mistaken for the start of a double tap.
local waitForRelease = true
local elapsed = 0

--- Forgets any in-progress press / first tap, so the next press starts a fresh double-tap attempt.
local function Reset()
 pressed, pressedAt, tapped, tappedAt = nil, nil, nil, nil
end

--- Input context was lost: drop any in-progress gesture and ignore triggers until
--- both are released.
function gesture.Abandon()
 waitForRelease = true
 Reset()
end

--- The native page unit if the flyout may take over input right now, else nil.
--- Refuses when: in combat, Edit Mode unlock is on, another gamepad UI owns the
--- buttons (native.UIBlocked), a text box has keyboard focus, a shoulder button is
--- held, or the native bar is not on page 1/2.
local function Context()
 if InCombatLockdown() or state.unlocked or native.UIBlocked() then return end
 local focus = GetCurrentKeyBoardFocus()
 if not safe(focus) or focus then return end
 local lb = IsKeyDown(GAMEPAD_SHOULDER_LEFT)
 local rb = IsKeyDown(GAMEPAD_SHOULDER_RIGHT)
 if not safe(lb) or not safe(rb) or lb or rb then return end
 local page, current = native.Page()
 if ns.IsFlyoutSourcePage(current) then return page end
end

--- OnUpdate handler: one tick of the state machine.
function gesture.Update(_, dt)
 elapsed = elapsed + dt
 if elapsed < gestureInterval then return end
 elapsed = 0
 local host = gesture.host
 if InCombatLockdown() then
  -- The secure holders own input in combat; just keep the native highlight in step.
  if host.ActiveSide() then native.SetFocusHidden(native.Page()) end
  return
 end
 local available, left, right = native.TriggersDown()
 if not available then return end
 if not safe(left) or not safe(right) or (left and right) then
  gesture.Abandon(); host.Close(); return
 end
 local side = left and sides.left or right and sides.right or nil
 if waitForRelease then
  if not side then waitForRelease = false end
  return
 end
 local active = state.active
 if not active and not pressed and not side and not tapped then return end
 local now = GetTime()
 local tapTime = settings.TapWindow() / 1000
 if tapped and now - tappedAt > tapTime then tapped, tappedAt = nil, nil end
 local page = Context()
 if not page then
  waitForRelease = side ~= nil
  Reset(); host.Close(); return
 end
 if active then
  if side ~= active or not native.ActionBarMatches(page, side.actionBar) then waitForRelease = side ~= nil; Reset(); host.Close() end
  if state.active then native.SetFocusHidden(page) end
  return
 end
 if not side then
  if pressed and now - pressedAt <= tapTime then tapped, tappedAt = pressed, pressedAt end
  pressed, pressedAt = nil, nil
 elseif side ~= pressed then
  local doubleTap = not pressed and tapped == side and now - tappedAt <= tapTime
  pressed, pressedAt = side, now
  tapped, tappedAt = nil, nil
  if doubleTap then host.Open(side, page) end
 end
end
