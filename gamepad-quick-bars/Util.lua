local _, ns = ...

-- Util.lua: shared helpers, constants, the per-side objects and the little bit
-- of mutable state more than one file needs. Loads first.
--
-- Files load in this order (see the .toc). Each file only uses what earlier
-- files published on `ns` while loading:
--
--   Util.lua       helpers, constants, sides, shared state
--   Settings.lua   saved variables, validated getters and setters
--   Native.lua     the ONLY code that touches Blizzard's gamepad UI internals
--   Display.lua    the cosmetic eight-icon HUD (insecure)
--   CombatTap.lua  secure double-tap sampler used in combat
--   Binder.lua     secure frames that carry the bindings (out of combat + in combat)
--   Gesture.lua    out-of-combat double-tap state machine
--   Flyout.lua     orchestration: visibility rules, open/close, events, Edit Mode, status
--   Slash.lua      /quickbars
--   Options.lua    the Options > AddOns page
--
-- Three earlier modules call back into Flyout.lua at runtime. Those are the
-- only backward edges, and each is an explicit hook slot that Flyout.lua fills
-- in while loading:
--   ns.display.onMoved(side)              a flyout was dragged in Edit Mode
--   ns.binder.onHolderShown(side, shown)  a combat holder opened or closed
--   ns.gesture.host                       {Open, Close, ActiveSide} for the poll
--
-- Every file shares one private table, `ns`, handed to it by the client as the
-- second value of `...`.

--- Returns true if `value` is a "secret value": the client hides some data from
--- addons during combat and any attempt to compare or do math on it errors.
---@param value any
---@return boolean
ns.IsSecret = function(value) return issecretvalue(value) end

--- Inverse of ns.IsSecret. Always check this before using a value read from a
--- native gamepad frame (e.g. `if Safe(x) and x == 1`), otherwise combat can throw.
---@param value any
---@return boolean
local function Safe(value) return not ns.IsSecret(value) end
ns.Safe = Safe

--- Chat-frame print with the addon's colored prefix.
---@param text any  converted with tostring()
function ns.Print(text) print('|cff88ccffGamepad Quick Bars:|r ' .. tostring(text)) end

--- Macro conditional for the secure "combat" state driver, shared by Binder.lua and
--- CombatTap.lua so both agree on when the flyout is usable. It resolves to:
---   'blocked'   dead, in a vehicle, on an override/possess bar, or in a pet battle
---   'combat'    in combat
---   'peaceful'  otherwise
ns.combatStateMacro = '[@player,dead][vehicleui][overridebar][possessbar][petbattle] blocked; [combat] combat; peaceful'

-- Bounds and default (all in milliseconds) for the double-tap window: how long
-- after the first trigger press the second press still counts as a double tap.
ns.tapMin, ns.tapMax, ns.tapDefault = 100, 400, 280

-- Which action page of each trigger action bar the flyout shows and fires. Hard-coded.
-- The flyout only opens while the native bar is on page 1 or 2 (IsFlyoutSourcePage),
-- so page 3 is the extra page it reads from. The label "Page 3" is also baked into
-- the binding names, display label, README and .toc.
ns.actionPage = 3

--- The flyout is only offered while the native bar is on page 1 or 2.
---@param page number|nil  current native page
---@return boolean
function ns.IsFlyoutSourcePage(page)
 return page == 1 or page == 2
end

-- The eight keys a flyout takes over. Order matters: keys[i] is the i-th button of
-- the native trigger action bar (1-4 dpad, 5-8 face) and fires slot i of the flyout.
ns.keys = {
 GAMEPAD_DPAD_LEFT or 'PADDLEFT',
 GAMEPAD_DPAD_TOP or 'PADDUP',
 GAMEPAD_DPAD_RIGHT or 'PADDRIGHT',
 GAMEPAD_DPAD_BOTTOM or 'PADDDOWN',
 GAMEPAD_FACE_LEFT or 'PAD3',
 GAMEPAD_FACE_TOP or 'PAD4',
 GAMEPAD_FACE_RIGHT or 'PAD2',
 GAMEPAD_FACE_BOTTOM or 'PAD1',
}

-- Geometry shared by the display (Display.lua) and the out-of-combat owner frame
-- (Binder.lua). icons[i] belongs to keys[i]:
--   atlas   suffix of the empty-slot art used when the native art is unavailable
--   x, y    offset of that icon inside the display
--   ex, ey  the same offset when the flyout is expanded (see below)
--
-- The offsets are the native bar's own button anchors: x/y are its collapsed
-- layout and ex/ey its expanded one, which it uses for the active bar while the
-- Edit Mode setting "Enable Action Bar Scaling" is on (Blizzard_GamepadActionBars/
-- ActionBarStyles.lua, leftSquareRightCircleStyleInfo). The native bar grows by
-- 58x18 when expanded, and the expanded display grows by the same amount.
ns.layout = {
 width = 220, height = 88,  -- size of a flyout display (and of the owner frame), in pixels
 expandedWidth = 278, expandedHeight = 106,
 contentOffsetY = -7,        -- icons and label sit this far below center (room for the name text)
 icons = {
  {atlas = 'generic-dpadleft', x = -92, y = 0, ex = -119, ey = 0},
  {atlas = 'generic-dpadup', x = -58, y = 17, ex = -75, ey = 23},
  {atlas = 'generic-dpadright', x = -24, y = 0, ex = -31, ey = 0},
  {atlas = 'generic-dpaddown', x = -58, y = -17, ex = -75, ey = -23},
  {atlas = 'xbox-x', x = 25, y = 0, ex = 32, ey = 0},
  {atlas = 'xbox-y', x = 55, y = 18, ex = 70, ey = 23},
  {atlas = 'xbox-b', x = 85, y = 0, ex = 108, ey = 0},
  {atlas = 'xbox-a', x = 55, y = -18, ex = 70, ey = -23},
 },
}

-- One object per trigger. Everything about a side lives here instead of in
-- parallel tables. Constants:
--   name          'left' | 'right' (also the key in the saved positions)
--   index         1 | 2 (the secure frames' naming scheme)
--   label         'LT' | 'RT'
--   actionBar     which native action bar the side reads (page.actionBars[actionBar])
--   direction     -1 | +1, places the default position left/right of center
--   trigger       binding name of the trigger
--   framePrefix   global name prefix of the side's combat frames (holder is
--                 framePrefix .. 'Owner', its buttons framePrefix .. 'Action' .. i)
--   other         the opposite side
-- Runtime, filled in lazily by later files:
--   display   Display.lua's display object
--   holder    Binder.lua's secure combat holder
--   receiver  CombatTap.lua's secure sampler frame
local function Side(name, index, label, actionBar, direction, trigger)
 return {
  name = name, index = index, label = label, actionBar = actionBar, direction = direction, trigger = trigger,
  framePrefix = 'GamepadQuickBarsCombatPage' .. label,
 }
end
local left = Side('left', 1, 'LT', 'leftBar', -1, GAMEPAD_TRIGGER_LEFT or 'PADLTRIGGER')
local right = Side('right', 2, 'RT', 'rightBar', 1, GAMEPAD_TRIGGER_RIGHT or 'PADRTRIGGER')
left.other, right.other = right, left
ns.sides = {left = left, right = right}
-- Both sides in a fixed order (left first), for loops.
ns.sideList = {left, right}

-- Mutable state read by more than one file:
--   unlocked  true while Edit Mode is open: flyouts become draggable, the gesture is off
--   active    side whose flyout is open out of combat, or nil
ns.state = {unlocked = false, active = nil}
