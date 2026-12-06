local _, ns = ...

-- CombatTap.lua: double-tap detection that keeps working in combat.
--
-- In combat, addon code can't change key bindings (see Binder.lua for taint and
-- combat lockdown). So a secure handler frame per trigger samples the physical
-- controller state from inside the restricted environment and, on a double tap, asks
-- the side's combat holder (Binder.lua) to bind the dpad/face buttons to its Page 3
-- action buttons.
--
-- The clock: secure code has no timer and no GetTime. We borrow Blizzard's
-- SecureStateDriverManager, which re-checks every registered condition every
-- `updatetime` seconds and right after certain events. "tap-clock" is registered
-- with the constant condition '1'; the router's snippet writes it back to 0, so every
-- manager pass changes it again, and each change runs our `_onattributechanged`
-- snippet securely. One change = one tick. Events also cause passes
-- (SecureStateDriver.lua: target/focus changes, modifier keys, page changes, ...), so
-- ticks are not evenly spaced: lots of those events during a double tap shorten the
-- window.
--
-- Two frame roles:
--   router    one frame. Owns the clock, listens for combat state changes, and
--             forwards each tick to the receivers.
--   receiver  one per side (side.receiver; frame names use side.index, LT = 1,
--             RT = 2). Holds that trigger's tap state as attributes and runs the
--             sample/release snippets.
--
-- IMPORTANT: the long [[ ... ]] strings below are not normal addon code. They run
-- in the restricted environment: only a small API is available, and they can't see
-- addon locals, `ns` or GetTime. They only get frame "handles" (`self`, `control`)
-- plus `...`, `name` and `value` as set up by the secure templates, so state lives in
-- frame attributes. GetFrameRef('x') returns a frame stored earlier with
-- SetFrameRef('x', frame) out of combat. Normal Lua comments inside them are fine.
--
-- Public API (ns.combatTap): Prepare, Owns, IsModifierCVar, Status.

-- The module table, exported as ns.combatTap for Flyout.lua.
local input = {}
ns.combatTap = input
local sides, sideList = ns.sides, ns.sideList
-- router: the clock frame (created lazily). Receivers live on side.receiver.
local router
-- True while the 'tap-clock' attribute driver is registered.
local ticking
-- modifierDrivers[index]: the macro condition currently registered for that trigger's modifier attribute, if any.
local modifierDrivers = {}
-- Seconds between samples we ask the state driver manager for while in combat.
-- Note: that interval is global, so this speeds up every addon's state drivers
-- (normally 0.2 s) while in combat.
local sampleInterval = .05
-- Fallback interval (seconds) if the manager's own interval cannot be read.
local defaultInterval = .2
local modifiers = ns.modifiers

-- Snippet "read-trigger", run on a receiver. Reads the raw gamepad state and returns
--   blocked   true if the opposite trigger or either shoulder button is down
--             (a chord such as LB+LT is not a double tap),
--   released  true if this trigger is known to be up,
--   held      true if this trigger is known to be down.
-- If the client exposes no gamepad state to secure code, neither released nor held
-- is true, which `sample` treats as "cannot tell" (/quickbars status shows whether
-- the state is readable).
local readTrigger = [[
 local state = GetGamePadState()
 local buttons = state and state.buttons
 if not buttons then return false, false end
 local driver = self:GetFrameRef("driver")
 local opposite = self:GetAttribute("opposite-index")
 local lb, rb = driver:GetAttribute("lb-index"), driver:GetAttribute("rb-index")
 local own = self:GetAttribute("trigger-index")
 local pressed = own and buttons[own]
 return (opposite and buttons[opposite]) or (lb and buttons[lb]) or (rb and buttons[rb]), pressed == false, pressed == true
]]

-- Snippet "release", run on a receiver. Forgets the pressed state and, if this
-- receiver opened the flyout, closes it by asking the holder to release.
local release = [[
 self:SetAttribute("pressed", nil)
 if self:GetAttribute("flyout") then
  self:SetAttribute("flyout", nil)
  self:GetFrameRef("holder"):RunAttribute("release")
 end
]]

-- Snippet "sample", run on a receiver once per tick. The argument `age` is true for
-- a normal clock tick and false for an extra sample (modifier change), so only clock
-- ticks count down the tap window.
--
-- State, kept in attributes:
--   pressed           the trigger is currently down
--   taps-left         ticks remaining in which a second press still counts (nil = none)
--   wait-for-release  ignore this trigger until it has been released
--   flyout            this receiver opened the flyout
--
-- Flow: blocked/unknown -> reset and wait for release. First press -> set pressed
-- and start the countdown (taps-left = window-ticks). Release -> keep counting.
-- Second press while still counting -> open the holder.
local sample = [[
 local age = ...
 if not self:GetAttribute("sample-trigger") then return end
 local blocked, released, held = self:RunAttribute("read-trigger")
 if blocked then
  self:SetAttribute("taps-left", nil)
  self:SetAttribute("wait-for-release", held and true or nil)
  self:RunAttribute("release")
  return
 end
 if not held and not released then
  self:SetAttribute("taps-left", nil)
  self:SetAttribute("wait-for-release", true)
  self:RunAttribute("release")
  return
 end
 if self:GetAttribute("wait-for-release") then
  if released then self:SetAttribute("wait-for-release", nil) end
  return
 end
 local ticks = self:GetAttribute("taps-left")
 local wasPressed = self:GetAttribute("pressed")
 if released then
  if wasPressed then self:RunAttribute("release") end
  if ticks and age then
   self:SetAttribute("taps-left", ticks > 1 and ticks - 1 or nil)
  end
  return
 end
 if wasPressed then
  if ticks and age then self:SetAttribute("taps-left", ticks > 1 and ticks - 1 or nil) end
  return
 end
 self:SetAttribute("pressed", true)
 if ticks then
  self:SetAttribute("taps-left", nil)
  local holder = self:GetFrameRef("holder")
  if not holder:IsShown() then
   self:SetAttribute("flyout", true)
   holder:RunAttribute("open")
   if not holder:IsShown() then self:SetAttribute("flyout", nil) end
  end
 else
  self:SetAttribute("taps-left", self:GetFrameRef("driver"):GetAttribute("window-ticks"))
 end
]]

-- Snippet "update-interval", run on the router with `enabled` as its argument.
-- While enabled it lowers the state driver manager's "updatetime" to `sample-interval`
-- so ticks are frequent enough to time a double tap, remembering the old value in
-- "previous-interval"; disabling restores it (only if nobody else changed it since).
-- It also converts the tap window from ms into a tick count ("window-ticks").
local updateInterval = [[
 local enabled = ...
 local manager = self:GetFrameRef("state-driver")
 local target = self:GetAttribute("sample-interval")
 local prior = self:GetAttribute("previous-interval")
 local configured = manager and tonumber(manager:GetAttribute("updatetime"))
 local interval = configured or self:GetAttribute("default-interval")
 if enabled then
  if manager and interval > target then
   self:SetAttribute("previous-interval", interval)
   manager:SetAttribute("updatetime", target)
   interval = target
  end
  self:SetAttribute("active-interval", interval)
  self:SetAttribute("window-ticks", ceil(self:GetAttribute("tap-window") / (1000 * (interval > 0 and interval or target))))
 else
  if manager and prior and configured == target then
   manager:SetAttribute("updatetime", prior)
  end
  self:SetAttribute("previous-interval", nil)
 end
]]

-- Snippet run as the router's _onattributechanged handler; `name`/`value` say which
-- attribute changed. It handles three attributes:
--   state-combat      entering/leaving combat: reset both receivers, start or stop the clock;
--   tap-clock         a tick: sample both receivers, then re-arm the clock by writing 0;
--   tap-modifier1/2   a trigger-mapped modifier changed: take one extra, non-clock sample.
local stateChange = [[
 if name == "state-combat" then
  for i = 1, 2 do
   local receiver = self:GetFrameRef("receiver" .. i)
   if receiver then
    receiver:SetAttribute("taps-left", nil)
    receiver:RunAttribute("release")
    local _, released = receiver:RunAttribute("read-trigger")
    receiver:SetAttribute("wait-for-release", not released and true or nil)
   end
  end
  local enabled = value == "combat" and self:GetAttribute("enabled")
  if enabled then self:SetAttribute("tap-clock", 0) end
  self:RunAttribute("update-interval", enabled)
 elseif name == "tap-clock" and value == 1 and self:GetAttribute("state-combat") == "combat" then
  if not self:GetAttribute("enabled") then return end
  for i = 1, 2 do
   local receiver = self:GetFrameRef("receiver" .. i)
   if receiver then receiver:RunAttribute("sample", true) end
  end
  self:SetAttribute("tap-clock", 0)
 elseif (name == "tap-modifier1" or name == "tap-modifier2") and self:GetAttribute("state-combat") == "combat" and self:GetAttribute("enabled") then
  local receiver = self:GetFrameRef(name == "tap-modifier1" and "receiver1" or "receiver2")
  if receiver then receiver:RunAttribute("sample", false) end
 end
]]

-- Pre-click guard on the holder's action buttons: if the trigger is no longer held,
-- drop the flyout instead of firing the Page 3 action. SecureHandlerWrapScript runs
-- it securely before the button's own OnClick; returning false cancels the click.
-- Inside it `control` is the holder.
local guard = [[
 local receiver = control:GetFrameRef("tap-receiver")
 if receiver:GetAttribute("flyout") then
  local blocked, _, held = receiver:RunAttribute("read-trigger")
  if blocked or not held then
   receiver:RunAttribute("release")
   return false
  end
 end
]]

--- Converts a binding name (e.g. "PADLTRIGGER") to its 1-based position in the
--- `buttons` array that GetGamePadState returns inside the secure environment.
--- Returns nil if the lookup is unavailable or secret.
---@param key string
---@return number|nil
local function Index(key)
 local index = C_GamePad.ButtonBindingToIndex(key)
 if not ns.IsSecret(index) and type(index) == 'number' and index >= 0 then return index + 1 end
end

--- Builds the router frame: gives it the state driver manager (to speed up the
--- clock) and the shoulder button indices. Called once. Its combat state driver is
--- registered at the end of input.Prepare, once `enabled` and the tap window are set
--- (see there).
local function CreateRouter()
 router = CreateFrame('Frame', 'GamepadQuickBarsCombatTap', UIParent, 'SecureHandlerAttributeTemplate')
 local manager = SecureStateDriverManager
 if not manager:IsForbidden() and manager:IsProtected() then
  router:SetFrameRef('state-driver', manager)
 end
 router:SetAttribute('sample-interval', sampleInterval)
 router:SetAttribute('default-interval', defaultInterval)
 router:SetAttribute('update-interval', updateInterval)
 router:SetAttribute('lb-index', Index(GAMEPAD_SHOULDER_LEFT))
 router:SetAttribute('rb-index', Index(GAMEPAD_SHOULDER_RIGHT))
 router:SetAttribute('_onattributechanged', stateChange)
end

--- Builds the receiver for `side` wired to its combat holder, and wraps each of the
--- holder's action buttons with `guard` so a button press cannot fire after the
--- trigger was let go.
local function CreateReceiver(side)
 local index, holder = side.index, side.holder
 local receiver = CreateFrame('Frame', 'GamepadQuickBarsCombatTap' .. index, UIParent, 'SecureHandlerBaseTemplate')
 receiver:SetFrameRef('driver', router)
 receiver:SetFrameRef('holder', holder)
 receiver:SetAttribute('trigger-index', Index(side.trigger))
 receiver:SetAttribute('opposite-index', Index(side.other.trigger))
 receiver:SetAttribute('read-trigger', readTrigger)
 receiver:SetAttribute('release', release)
 receiver:SetAttribute('sample', sample)
 router:SetFrameRef('receiver' .. index, receiver)
 holder:SetFrameRef('tap-receiver', receiver)
 for _, action in ipairs(holder.actions) do
  SecureHandlerWrapScript(action, 'OnClick', holder, guard)
 end
 side.receiver = receiver
end

--- True if a CVAR_UPDATE name is one of the emulated-modifier CVars, meaning the
--- key spelling the holders bind may have changed.
---@param name any
---@return boolean
function input.IsModifierCVar(name)
 if ns.IsSecret(name) or type(name) ~= 'string' then return false end
 name = name:lower()
 for _, entry in ipairs(modifiers) do
  if name == entry[2]:lower() then return true end
 end
 return false
end

--- True while this side's receiver opened the currently open flyout. Used to show the combat glow.
function input.Owns(side)
 local receiver = side.receiver
 return receiver and receiver:GetAttribute('flyout') == true
end

--- Out of combat only: (re)configure everything the secure snippets need.
--- Creates the router and receivers on first use (for each side that has a combat
--- holder), records whether each trigger's physical state is readable, sets the
--- tap-prefix for emulated modifiers, registers the per-trigger modifier drivers,
--- passes in the tap window, and starts or stops the clock depending on the setting
--- and on whether any trigger is supported.
---@param tapWindow number double-tap window in ms
function input.Prepare(tapWindow)
 if InCombatLockdown() then return end
 local enabled = ns.settings.CombatTap()
 local supported = false
 if enabled and (sides.left.holder or sides.right.holder) then
  if not router then CreateRouter() end
  for _, side in ipairs(sideList) do
   if side.holder and not side.receiver then CreateReceiver(side) end
  end
  local prefixes = {ns.TriggerPrefixes()}
  for _, side in ipairs(sideList) do
   local receiver, index = side.receiver, side.index
   if receiver then
    local prefix = prefixes[index]
    local available = receiver:GetAttribute('trigger-index') ~= nil
    receiver:SetAttribute('sample-trigger', available)
    supported = supported or available
    side.holder:SetAttribute('tap-prefix', prefix)
    local condition = available and prefix ~= '' and ('[mod:' .. prefix:sub(1, -2):lower():gsub('-', '/') .. '] down; up') or nil
    if modifierDrivers[index] ~= condition then
     local attribute = 'tap-modifier' .. index
     if modifierDrivers[index] then UnregisterAttributeDriver(router, attribute) end
     if condition then RegisterAttributeDriver(router, attribute, condition) end
     modifierDrivers[index] = condition
    end
   end
  end
 end
 if not router then return end
 router:SetAttribute('tap-window', tapWindow)
 if not enabled then
  for index = 1, #sideList do
   if modifierDrivers[index] then
    UnregisterAttributeDriver(router, 'tap-modifier' .. index)
    modifierDrivers[index] = nil
   end
  end
 end
 router:SetAttribute('enabled', enabled and supported)
 if enabled and supported and not ticking then
  RegisterAttributeDriver(router, 'tap-clock', '1')
  ticking = true
 elseif (not enabled or not supported) and ticking then
  UnregisterAttributeDriver(router, 'tap-clock')
  ticking = nil
 end
 -- Registered last: RegisterStateDriver evaluates the condition right away, so when
 -- this first runs in combat (PLAYER_REGEN_DISABLED) the combat handler must already
 -- see `enabled` and the tap window, or the double tap stays off for that fight.
 if not router:GetAttribute('state-combat') then RegisterStateDriver(router, 'combat', ns.combatStateMacro) end
end

--- Prints combat double-tap state: on/off, polling interval, whether the controller
--- state is readable, and per-trigger button lookup.
function input.Status()
 ns.Print('Combat double-tap: ' .. (ns.settings.CombatTap() and 'on' or 'off'))
 local interval = router and router:GetAttribute('active-interval')
 if type(interval) == 'number' then ns.Print(('Combat polling interval: %.0f ms'):format(interval * 1000)) end
 -- The same call secure code makes through GetGamePadState (RestrictedEnvironment.lua).
 ns.Print('Controller state: ' .. (C_GamePad.GetDeviceMappedState() ~= nil and 'readable' or 'unavailable (combat double tap cannot work)'))
 for _, side in ipairs(sideList) do
  local receiver = side.receiver
  if receiver then
   local support = receiver:GetAttribute('sample-trigger') and 'trigger index resolved' or 'trigger index unavailable'
   ns.Print(side.trigger .. ': ' .. support .. (receiver:GetAttribute('flyout') and ', flyout open' or ''))
  end
 end
end
