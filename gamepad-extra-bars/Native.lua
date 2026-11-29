local _, ns = ...

-- Native.lua: the one adapter over Blizzard's gamepad UI internals.
--
-- GamepadMainActionBarFrame and its PageUnit, GamepadActionBarBindingUtil,
-- C_GamepadUI, GamepadSharedUtility, SmartNavigation, GamepadMode and
-- EditModeManagerFrame are undocumented internals of the Forever client and the
-- most likely thing to break on a patch, so nothing outside this file reads them.
-- Every reader checks for missing APIs and secret values and degrades to "not
-- available" instead of erroring.
--
-- Not covered here: the secure snippets in CombatTap.lua call GetGamePadState()
-- and lower SecureStateDriverManager's "updatetime" from inside the restricted
-- environment, which insecure code like this file cannot wrap.
--
-- Public API (ns.native): Ready, UIBlocked, Page, ReadActionBar, ActionBarMatches,
-- SlotAtlas, HighlightEnabled, ScalingEnabled, CompactEnabled, CompactPlacement,
-- IsValidSlot, SetFocusHidden, TriggersDown, HookEditMode.

local native = {}
ns.native = native
local safe = ns.Safe

-- The native bar's focus highlight texture we hid, and its original alpha (see SetFocusHidden).
local hiddenFocus, hiddenFocusAlpha

--- True when the native Gamepad UI is actually the active input mode and its
--- binding manager exists. CVar `InputDeviceInterfaceStyle` == 1 means "gamepad
--- interface". If this is false the flyout has nothing to hook into.
---@return boolean
function native.Ready()
 local style = C_CVar.GetCVar('InputDeviceInterfaceStyle')
 return safe(style) and tonumber(style) == 1 and GamepadSharedUtility ~= nil and GamepadSharedUtility.InputBindingManager ~= nil
end

--- True while some other gamepad UI owns the dpad/face buttons, meaning the flyout
--- must NOT grab them. Blocked when any of these hold:
---   1. the native UI is not ready (native.Ready),
---   2. the binding manager has no IsOnlyCoreBindingSetActive, or reports that a
---      non-core binding set is active (a menu/panel pushed its own bindings),
---   3. SmartNavigation (the cursor-style navigation) is shown and focused on a
---      visible button.
--- When unsure (a value is secret or an API is missing) it errs on the side of
--- "blocked" so we never steal input from a menu.
---@return boolean
function native.UIBlocked()
 if not native.Ready() then return true end
 local manager = GamepadSharedUtility.InputBindingManager
 if type(manager.IsOnlyCoreBindingSetActive) ~= 'function' then return true end
 local core = manager:IsOnlyCoreBindingSetActive()
 if not safe(core) or core ~= true then return true end
 local nav = SmartNavigation
 if nav and not (nav.IsForbidden and nav:IsForbidden()) and nav:IsShown() and nav.GetCurrentButton then
  local button = nav:GetCurrentButton()
  if button and not (button.IsForbidden and button:IsForbidden()) then
   local visible = button:IsVisible()
   if not safe(visible) or visible then return true end
  end
 end
 return false
end

--- The native action bar's page unit and its current page number, or nothing if the
--- native bar is hidden, its state is secret, or it is in Edit Mode (unless
--- `allowEditMode`). The page unit is opaque to callers; pass it back into the
--- functions below.
---
--- Blizzard's Edit Mode puts the native bar into edit mode before any addon hook
--- runs, so code that only needs to read the action bar while our own Edit Mode unlock
--- is active (the displays) passes allowEditMode. Anything that takes over input
--- must not.
---@param allowEditMode boolean|nil
---@return table|nil page
---@return number|nil current
function native.Page(allowEditMode)
 local main = GamepadMainActionBarFrame
 if not main or not safe(main.editModeActive) or (main.editModeActive and not allowEditMode) or not main:IsVisible() then return end
 local page = main.PageUnit
 local current = page and page.GetCurrentPage and page:GetCurrentPage()
 if safe(current) and type(current) == 'number' then return page, current end
end

--- Reads a native trigger action bar and works out, for each of its first `count`
--- buttons, which absolute action slot the `actionPage` version lives in. Returns
--- nothing if any piece of the native API is missing or secret, so callers just bail.
---@param page table        native page unit (from native.Page)
---@param actionBar string  'leftBar' | 'rightBar'
---@param count number      number of buttons to read
---@param actionPage number which action page to resolve the slots on
---@return table|nil bar    the native bar
---@return table|nil slots  slots[1..count], absolute action slot numbers
function native.ReadActionBar(page, actionBar, count, actionPage)
 local lookup = GamepadActionBarBindingUtil and GamepadActionBarBindingUtil.GetGamepadStorageSlotIndexFromPageAndPageUnitSlotID
 local bar = page.actionBars and page.actionBars[actionBar]
 if not lookup or not bar or not bar.GetActionButtonByIndex then return end
 local slots = {}
 for i = 1, count do
  local button = bar:GetActionButtonByIndex(i)
  local id = button and button.GetGamepadPageUnitSlotID and button:GetGamepadPageUnitSlotID()
  if not safe(id) or type(id) ~= 'number' then return end
  local slot = lookup(actionPage, id)
  if not safe(slot) or type(slot) ~= 'number' then return end
  slots[i] = slot
 end
 return bar, slots
end

--- True if the bar the native UI currently shows is the standard action bar `actionBar` (or a
--- stance bar overriding it). Stops the flyout opening over, say, a vehicle bar.
---@param page table   native page unit
---@param actionBar string  'leftBar' | 'rightBar'
---@return boolean
function native.ActionBarMatches(page, actionBar)
 local active = page.activeBar
 if not safe(active) or not active or not page.actionBars then return false end
 local standard = page.actionBars[actionBar]
 if active == standard then return true end
 -- A stance/form bar can replace the native trigger action bar on the current page.
 if standard and active == page.actionBars.stanceBar and active.IsBarActivelyOverridingActionBar then
  local overriding = active:IsBarActivelyOverridingActionBar(standard)
  return safe(overriding) and overriding
 end
 return false
end

--- The empty-slot atlas the native bar uses for button `index`, so the flyout
--- matches the player's theme. Nil if unavailable or secret.
---@param bar table  native bar (from native.ReadActionBar)
---@param index number
---@return string|nil
function native.SlotAtlas(bar, index)
 local button = bar:GetActionButtonByIndex(index)
 local slotArt = button and button.SlotArt
 local atlas = slotArt and slotArt.GetAtlas and slotArt:GetAtlas()
 if safe(atlas) and type(atlas) == 'string' then return atlas end
end

--- The native bar's "show highlight" Edit Mode setting. Unknown counts as on.
---@return boolean
function native.HighlightEnabled()
 local setting = GamepadMainActionBarFrame and GamepadMainActionBarFrame.showHighlight
 return not safe(setting) or setting ~= false
end

--- The native bar's "Enable Action Bar Scaling" Edit Mode setting (shouldExpand),
--- which makes the active bar's buttons larger. Unknown counts as on, the preset default.
---@return boolean
function native.ScalingEnabled()
 local setting = GamepadMainActionBarFrame and GamepadMainActionBarFrame.shouldExpand
 return not safe(setting) or setting ~= false
end

--- The native bar's "Compact" Edit Mode setting (useCompactLayout): all four action bars
--- share one spot and only the active one shows. Unknown counts as off.
---@return boolean
function native.CompactEnabled()
 local setting = GamepadMainActionBarFrame and GamepadMainActionBarFrame.useCompactLayout
 return safe(setting) and setting == true
end

--- Where the native action bar `actionBar` is drawn in compact mode, in UIParent units: the
--- center of the page unit's BottomCenteredAnchor (compact mode anchors every action bar
--- there, each centered on it; PageUnit.lua RefreshCompactLayout) and the action bar's
--- scale relative to UIParent. Nothing if unavailable or secret.
---@param actionBar string  'leftBar' | 'rightBar'
---@return number|nil x
---@return number|nil y
---@return number|nil scale
function native.CompactPlacement(actionBar)
 local main = GamepadMainActionBarFrame
 local page = main and main.PageUnit
 local anchor = page and page.BottomCenteredAnchor
 local bar = page and page.actionBars and page.actionBars[actionBar]
 if not anchor or not bar then return end
 local x, y = anchor:GetCenter()
 local anchorScale, barScale = anchor:GetEffectiveScale(), bar:GetEffectiveScale()
 if not safe(x) or not safe(y) or not safe(anchorScale) or not safe(barScale) or not x or not y then return end
 local parentScale = UIParent:GetEffectiveScale()
 return x * anchorScale / parentScale, y * anchorScale / parentScale, barScale / parentScale
end

--- Whether an action slot is a valid gamepad storage slot.
---@param slot number
---@return boolean
function native.IsValidSlot(slot)
 local allowed = C_GamepadUI.IsValidGamepadActionStorageSlotIndex(slot)
 return safe(allowed) and allowed
end

--- Hide the native bar's focus highlight while a flyout owns the input, restore it
--- after. Call with the native page to hide, or with nothing to restore.
---@param page table|nil
function native.SetFocusHidden(page)
 local bar = page and page.activeBar
 local focus = safe(bar) and bar and bar.BackgroundFocus
 if not safe(focus) or (focus and focus.IsForbidden and focus:IsForbidden()) then focus = nil end
 if focus == hiddenFocus then return end
 if hiddenFocus and not (hiddenFocus.IsForbidden and hiddenFocus:IsForbidden()) then
  local alpha = hiddenFocus:GetAlpha()
  if safe(alpha) and alpha == 0 then hiddenFocus:SetAlpha(hiddenFocusAlpha) end
 end
 hiddenFocus, hiddenFocusAlpha = nil, nil
 if not focus or not focus.GetAlpha or not focus.SetAlpha then return end
 local alpha = focus:GetAlpha()
 if not safe(alpha) or type(alpha) ~= 'number' then return end
 hiddenFocus, hiddenFocusAlpha = focus, alpha
 if alpha ~= 0 then focus:SetAlpha(0) end
end

--- Whether LT and RT are held, as the native gamepad mode sees them.
---@return boolean available  false if the native API is missing
---@return any left   may be secret; check with ns.Safe
---@return any right  may be secret; check with ns.Safe
function native.TriggersDown()
 if not GamepadMode or not GamepadMode.IsLeftModifierDown or not GamepadMode.IsRightModifierDown then return false end
 return true, GamepadMode.IsLeftModifierDown(), GamepadMode.IsRightModifierDown()
end

--- Calls onShow/onHide when Edit Mode opens/closes. They run after Blizzard's own
--- handlers, i.e. after the native bar has already entered/left edit mode.
---@param onShow function
---@param onHide function
function native.HookEditMode(onShow, onHide)
 if EditModeManagerFrame then
  EditModeManagerFrame:HookScript('OnShow', onShow)
  EditModeManagerFrame:HookScript('OnHide', onHide)
 end
end
