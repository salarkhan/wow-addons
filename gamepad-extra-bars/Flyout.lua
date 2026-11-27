local _, ns = ...

-- Flyout.lua: the feature itself. Double-tap LT or RT and hold the second press to
-- temporarily bind the dpad and face buttons to that trigger's Page 3 slots, with a
-- small display of the eight icons.
--
-- Vocabulary used throughout this file:
--   side     'left' (LT) or 'right' (RT). Each side has its own flyout.
--   display  the visual part: a plain frame showing the eight icons. Purely cosmetic.
--   owner    the one secure frame that carries the override bindings OUT of combat.
--   holder   one secure frame per side that carries the bindings IN combat.
--   slots    absolute action-bar slot numbers; slots[i] is what key i fires.
--
-- Why two input paths: addons may not change bindings in combat, so
--   * out of combat, an OnUpdate poll (Update below) detects the double tap and
--     applies override bindings on `owner`;
--   * in combat, the bindings are pre-wired on the secure `holder` frames, whose
--     restricted snippets (strings below) show/hide themselves and bind the keys.
--     They are triggered either by the sampler in CombatTap.lua or by the manual
--     "Hold ... in combat" keybinding.
--
-- File layout: constants and state, geometry/settings helpers, the display (icons,
-- tooltips, drag), combat holders, the out-of-combat gesture state machine, events,
-- Edit Mode unlock, and the `ns.flyout` API that Core.lua's slash command calls.

-- CombatTap.lua loads before this file (see the .toc), so ns.combatTap exists here.
local combatTap = ns.combatTap
local safe = ns.Safe
-- Which action page of each trigger bank the flyout shows and fires. Hard-coded.
-- The flyout only opens while the native bar is on page 1 or 2 (IsFlyoutSourcePage),
-- so page 3 is the extra page it reads from. The label "Page 3" is also baked into
-- the binding names, display label, README and .toc.
local actionPage = 3
-- Size of a flyout display (and of the out-of-combat owner frame), in pixels.
local width, height = 220, 88
-- Icons and the label sit this many pixels below the frame's center (leaves room for the name text).
local contentOffsetY = -7
-- Anchor for the invisible 1x1 secure frames: far enough off-screen to never be seen or clicked.
local offscreen = -100
-- Seconds between runs of the out-of-combat gesture poll.
local gestureInterval = .012
-- The eight keys a flyout takes over. Order matters: keys[i] is the i-th button of
-- the native trigger bank (1-4 dpad, 5-8 face). Each entry is
--   {binding key, atlas name for the empty-slot art, x offset, y offset}
-- where the offsets position that icon inside the display.
local keys = {
 {GAMEPAD_DPAD_LEFT or 'PADDLEFT', 'generic-dpadleft', -92, 0},
 {GAMEPAD_DPAD_TOP or 'PADDUP', 'generic-dpadup', -58, 17},
 {GAMEPAD_DPAD_RIGHT or 'PADDRIGHT', 'generic-dpadright', -24, 0},
 {GAMEPAD_DPAD_BOTTOM or 'PADDDOWN', 'generic-dpaddown', -58, -17},
 {GAMEPAD_FACE_LEFT or 'PAD3', 'xbox-x', 25, 0},
 {GAMEPAD_FACE_TOP or 'PAD4', 'xbox-y', 55, 18},
 {GAMEPAD_FACE_RIGHT or 'PAD2', 'xbox-b', 85, 0},
 {GAMEPAD_FACE_BOTTOM or 'PAD1', 'xbox-a', 55, -18},
}
-- Per-side constants: which native bank the side reads (page.actionBars[bank]),
-- the label text, and `direction` (-1/+1) for placing the default position left/right
-- of screen center. combatButton/combatBinding are filled in just below.
local sides = {
 left = {bank = 'leftBar', label = 'LT', direction = -1},
 right = {bank = 'rightBar', label = 'RT', direction = 1},
}
-- Native atlas art used to paint the icons: dpad slots are square, face buttons circular.
local art = {
 square = {prefix = 'gamepad-actionbar-squareslot-', mask = 'SquareMask', size = 32, border = 'UI-HUD-ActionBar-IconFrame-Border', glow = 'gamepad-actionbar-fx-squareglw', swipe = 'Interface\\Buttons\\WHITE8X8'},
 circle = {prefix = 'gamepad-actionbar-circleslot-', mask = 'CircleMask', size = 30, border = 'gamepad-actionbar-circleslot-iconframe-border', glow = 'gamepad-actionbar-fx-circglw', swipe = 'Interface\\CharacterFrame\\TempPortraitAlphaMask'},
}
-- Runtime state.
--   owner                 secure frame holding the out-of-combat override bindings
--   active                side whose flyout is open out of combat, or nil
--   pressed, pressedAt    side whose trigger is currently down, and GetTime() it went down
--   tapped, tappedAt      side that was just tapped once (waiting for the second tap),
--                         and when that first press started
local owner, active, pressed, pressedAt, tapped, tappedAt
-- buttons[i]    the secure action buttons the out-of-combat bindings click
-- displays[side] the display for a side (created lazily)
-- revealed[side] true once that flyout has been used; drives the 'afterUse' visibility mode
local buttons, displays, revealed = {}, {}, {}
-- combatHolders[side]: the secure per-side frame that owns the bindings in combat.
local combatHolders = {}
-- True means "ignore triggers until both are released". Set whenever input context
-- is lost (menu opened, combat, both triggers down) so a trigger that is already held
-- cannot be mistaken for the start of a double tap.
local waitForRelease = true
-- True while Edit Mode is open: flyouts become draggable and the gesture is disabled.
local unlocked = false
-- The native bar's focus highlight texture we hid, and its original alpha (see SetNativeFocus).
local nativeFocus, nativeFocusAlpha

-- Key Bindings UI entries for the manual "Hold ... in combat" fallback (see Bindings.xml).
BINDING_HEADER_GAMEPADEXTRABARS = 'Gamepad Extra Bars'
for _, spec in pairs(sides) do
 spec.combatButton = 'GamepadExtraBarsCombatPage' .. spec.label
 spec.combatBinding = 'CLICK ' .. spec.combatButton .. ':LeftButton'
 _G['BINDING_NAME_' .. spec.combatBinding] = 'Hold ' .. spec.label .. ' Page 3 flyout in combat'
end

--- Which side's flyout currently owns the input, or nil. In combat that is the
--- holder that is shown; out of combat it is `active`.
---@return 'left'|'right'|nil
local function ActiveSide()
 if InCombatLockdown() then
  for side, holder in pairs(combatHolders) do
   if holder:IsShown() then return side end
  end
 elseif active and owner:IsShown() then
  return active
 end
end

--- Where and how big to draw a side's flyout. Uses the saved position (stored as
--- fractions of the screen) or a default left/right of center, then clamps it so the
--- whole frame stays on screen.
---@param side 'left'|'right'
---@return number x  center x in UIParent pixels
---@return number y  center y in UIParent pixels
---@return number scale
local function ResolvePlacement(side)
 local spec = sides[side]
 local settings = ns.Settings()
 local scale = settings.scale or 1
 local w, h = UIParent:GetWidth(), UIParent:GetHeight()
 local pos = settings.positions and settings.positions[side]
 local x, y
 if type(pos) == 'table' and type(pos.x) == 'number' and type(pos.y) == 'number' then x, y = pos.x * w, pos.y * h end
 x = x or w / 2 + spec.direction * math.min(w * .24, 245)
 y = y or h * .36
 local halfWidth, halfHeight = math.min(w, width * scale) / 2, math.min(h, height * scale) / 2
 return math.max(halfWidth, math.min(w - halfWidth, x)), math.max(halfHeight, math.min(h - halfHeight, y)), scale
end

--- Forgets any in-progress press / first tap, so the next press starts a fresh double-tap attempt.
local function ResetGesture()
 pressed, pressedAt, tapped, tappedAt = nil, nil, nil, nil
end

--- Normalized visibility setting: 'held' (only while holding), 'afterUse' (stays
--- visible once used) or 'always'. Anything unrecognized becomes 'afterUse'.
---@return string
local function Visibility()
 local value = ns.Settings().visibility
 if value == 'held' or value == 'always' then return value end
 return 'afterUse'
end

--- Double-tap window in ms, clamped to [ns.tapMin, ns.tapMax] and rounded to 10.
local function TapWindow()
 local value = ns.Settings().tapWindow
 if type(value) ~= 'number' or value ~= value then return ns.tapDefault end
 return math.floor(math.max(ns.tapMin, math.min(ns.tapMax, value)) / 10 + .5) * 10
end

--- The native action bar's page unit and its current page number, or nothing if the
--- native bar is hidden, in Edit Mode, or its state is secret.
---@return table|nil page
---@return number|nil current
local function NativePage()
 local main = GamepadMainActionBarFrame
 if not main or not safe(main.editModeActive) or main.editModeActive or not main:IsVisible() then return end
 local page = main.PageUnit
 local current = page and page.GetCurrentPage and page:GetCurrentPage()
 if safe(current) and type(current) == 'number' then return page, current end
end

--- The flyout is only offered while the native bar is on page 1 or 2.
local function IsFlyoutSourcePage(page)
 return page == 1 or page == 2
end

--- Reads the native LT/RT bank for `side` and works out, for each of its eight
--- buttons, which absolute action slot the Page 3 version lives in. Returns nothing
--- if any piece of the native API is missing or secret, so callers just bail.
---@param page table  native page unit (from NativePage)
---@param side 'left'|'right'
---@return table|nil bar    the native bar
---@return table|nil slots  slots[1..8], absolute action slot numbers
local function ReadBank(page, side)
 local lookup = GamepadActionBarBindingUtil and GamepadActionBarBindingUtil.GetGamepadStorageSlotIndexFromPageAndPageUnitSlotID
 local bar = page.actionBars and page.actionBars[sides[side].bank]
 if not lookup or not bar or not bar.GetActionButtonByIndex then return end
 local slots = {}
 for i = 1, #keys do
  local button = bar:GetActionButtonByIndex(i)
  local id = button and button.GetGamepadPageUnitSlotID and button:GetGamepadPageUnitSlotID()
  if not safe(id) or type(id) ~= 'number' then return end
  local slot = lookup(actionPage, id)
  if not safe(slot) or type(slot) ~= 'number' then return end
  slots[i] = slot
 end
 return bar, slots
end

--- The action slot behind icon `index` if the user may edit it right now (not in
--- combat, not in Edit Mode, display visible, valid storage slot), else nil.
local function EditableSlot(display, index)
 if InCombatLockdown() or unlocked or not display.frame:IsVisible() or not ns.NativeReady() then return end
 local slot = display.slots and display.slots[index]
 if not slot then return end
 local valid = C_GamepadUI and C_GamepadUI.IsValidGamepadActionStorageSlotIndex
 local allowed = not valid or valid(slot)
 if safe(allowed) and allowed then return slot end
end

--- Lets icons be dragged onto/off like a normal action bar, out of combat only.
--- Dropping places the cursor's spell in that slot; dragging picks it up, honouring
--- the "lock action bars" setting and its pickup modifier key.
local function EnableDrag(cell, display, index)
 cell:EnableMouse(true)
 cell:RegisterForDrag('LeftButton')
 cell:SetScript('OnReceiveDrag', function()
  local slot = EditableSlot(display, index)
  if not slot or not PlaceAction then return end
  local cursor = GetCursorInfo()
  if safe(cursor) and cursor then PlaceAction(slot) end
 end)
 cell:SetScript('OnDragStart', function()
  local slot = EditableSlot(display, index)
  if not slot or not PickupAction then return end
  local cursor = GetCursorInfo()
  if not safe(cursor) or cursor then return end
  local locked = Settings and Settings.GetValue and Settings.GetValue('lockActionBars')
  local modified = IsModifiedClick and IsModifiedClick('PICKUPACTION')
  if not safe(locked) or not safe(modified) or (locked and not modified) then return end
  local copy = IsAnyIconSelectorPopupFrameShown and IsAnyIconSelectorPopupFrameShown()
  if safe(copy) then PickupAction(slot, copy) end
 end)
end

--- Hides the tooltip if this icon owns it and stops it refreshing.
local function HideActionTooltip(cell)
 cell.UpdateTooltip = nil
 if GameTooltip and GameTooltip:IsOwned(cell) then GameTooltip:Hide() end
end

--- Shows the action tooltip for an icon. Assigned to cell.UpdateTooltip so the
--- client re-calls it to keep the tooltip fresh while hovered.
local function ShowActionTooltip(cell)
 if not GameTooltip or not cell.actionSlot then return end
 local hasAction = cell.hasIcon
 if C_ActionBar and C_ActionBar.HasAction then hasAction = C_ActionBar.HasAction(cell.actionSlot) end
 if not safe(hasAction) or not hasAction then HideActionTooltip(cell) return end
 if C_CVar and C_CVar.GetCVarBool and C_CVar.GetCVarBool('UberTooltips') and GameTooltip_SetDefaultAnchor then
  GameTooltip_SetDefaultAnchor(GameTooltip, cell)
 else
  GameTooltip:SetOwner(cell, 'ANCHOR_RIGHT')
 end
 local refresh = GameTooltip:SetAction(cell.actionSlot)
 cell.UpdateTooltip = safe(refresh) and refresh and ShowActionTooltip or nil
end

--- Saves where the user dragged a flyout, as fractions of the screen (so it survives
--- resolution and scale changes). Accounts for the frame's own scale.
local function SavePosition(side, display)
 local frame = display.frame
 local x, y = frame:GetCenter()
 if not x or not y then return end
 local scale = frame:GetScale()
 local w, h = UIParent:GetWidth(), UIParent:GetHeight()
 if w <= 0 or h <= 0 then return end
 local db = ns.db
 if not db then return end
 db.positions = db.positions or {}
 db.positions[side] = {x = x * scale / w, y = y * scale / h}
 display.x, display.y = nil, nil
end

-- Forward declaration: CreateDisplay's drag handler calls RefreshDisplay, which is defined further down.
local RefreshDisplay

--- Builds the visual frame for a side: background, an "LT/RT Page 3" label (only
--- shown in Edit Mode) and eight icon cells. Each cell stacks, back to front: shadow,
--- empty-slot art, icon (masked), border, glow, cooldown, stack count and name text.
--- Returns the display table {frame, icons}.
local function CreateDisplay(side)
 local frame = CreateFrame('Frame', 'GamepadExtraBarsDisplay' .. sides[side].label, UIParent)
 frame:Hide()
 frame:SetSize(width, height)
 frame:EnableMouse(false)
 frame:SetMovable(true)
 frame:SetClampedToScreen(true)
 frame:RegisterForDrag('LeftButton')
 frame.BackgroundFocus = frame:CreateTexture(nil, 'BACKGROUND')
 frame.BackgroundFocus:SetAtlas('gamepad-actionbar-focus-bg-section')
 frame.BackgroundFocus:SetSize(512, 160)
 frame.BackgroundFocus:SetPoint('CENTER', 0, contentOffsetY)
 frame.BackgroundFocus:SetAlpha(.375)
 frame.BackgroundFocus:Hide()
 frame.Label = frame:CreateFontString(nil, 'OVERLAY', 'GameFontNormalLarge')
 frame.Label:SetPoint('CENTER', 0, contentOffsetY)
 frame.Label:SetText(sides[side].label .. ' Page 3')
 frame.Label:Hide()
 local display = {frame = frame, icons = {}}
 frame:SetScript('OnDragStart', function(self) if unlocked then self:StartMoving() end end)
 frame:SetScript('OnDragStop', function(self)
  self:StopMovingOrSizing()
  SavePosition(side, display)
  RefreshDisplay(side, true)
 end)
 for i, key in ipairs(keys) do
  local cell = CreateFrame('Frame', nil, frame)
  cell:SetPoint('CENTER', frame, 'CENTER', key[3], key[4] + contentOffsetY)
  EnableDrag(cell, display, i)
  cell:SetScript('OnEnter', ShowActionTooltip)
  cell:SetScript('OnLeave', HideActionTooltip)
  cell:SetScript('OnHide', HideActionTooltip)
  cell.shadow = cell:CreateTexture(nil, 'BACKGROUND', nil, -1)
  cell.shadow:SetAllPoints()
  cell.SlotArt = cell:CreateTexture(nil, 'BACKGROUND')
  cell.SlotArt:SetAllPoints()
  cell.icon = cell:CreateTexture(nil, 'ARTWORK')
  cell.icon:SetAllPoints()
  cell.mask = cell:CreateMaskTexture()
  cell.mask:SetPoint('TOPLEFT', 3, -3)
  cell.mask:SetPoint('BOTTOMRIGHT', -3, 3)
  cell.mask:Show()
  cell.border = cell:CreateTexture(nil, 'OVERLAY')
  cell.border:SetAllPoints()
  cell.normal = cell:CreateTexture(nil, 'OVERLAY', nil, 1)
  cell.normal:SetAllPoints()
  cell.focusGlow = cell:CreateTexture(nil, 'OVERLAY', nil, 2)
  cell.focusGlow:SetPoint('TOPLEFT', -4, 4)
  cell.focusGlow:SetPoint('BOTTOMRIGHT', 4, -4)
  cell.focusGlow:Hide()
  cell.cooldown = CreateFrame('Cooldown', nil, cell, 'CooldownFrameTemplate')
  cell.cooldown:SetAllPoints(cell.icon)
  cell.count = cell:CreateFontString(nil, 'OVERLAY', 'NumberFontNormalSmall')
  cell.count:SetPoint('BOTTOMRIGHT', -2, 2)
  local textOverlay = CreateFrame('Frame', nil, cell)
  textOverlay:SetAllPoints()
  if textOverlay.SetFrameLevel and cell.cooldown.GetFrameLevel then textOverlay:SetFrameLevel(cell.cooldown:GetFrameLevel() + 1) end
  cell.Name = textOverlay:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmallOutline')
  cell.Name:SetPoint('BOTTOM', 0, 2)
  cell.Name:SetWidth(36)
  if cell.Name.SetMaxLines then cell.Name:SetMaxLines(1) end
  display.icons[i] = cell
 end
 return display
end

--- Applies the native slot art to each icon. Dpad slots (1-4) use square art, face
--- buttons (5-8) circle art. Static textures are set once (cell.painted); the empty-slot
--- atlas is re-read each time from the native button so it matches the player's theme.
local function Paint(display)
 for i, cell in ipairs(display.icons) do
  local style = art[i <= 4 and 'square' or 'circle']
  if not cell.painted then
   cell.painted = true
   cell:SetSize(style.size, style.size)
   cell.shadow:SetAtlas(style.prefix .. 'dropshadow')
   cell.mask:SetAtlas(style.mask)
   cell.icon:AddMaskTexture(cell.mask)
   cell.normal:SetAtlas(style.prefix .. 'border-normal')
   cell.focusGlow:SetAtlas(style.glow)
   cell.border:SetAtlas(style.border)
   if cell.cooldown.SetSwipeTexture then cell.cooldown:SetSwipeTexture(style.swipe) end
  end
  local native = display.bar:GetActionButtonByIndex(i)
  local slotArt = native and native.SlotArt
  local atlas = slotArt and slotArt.GetAtlas and slotArt:GetAtlas()
  if not safe(atlas) or type(atlas) ~= 'string' then atlas = style.prefix .. keys[i][2] .. '-normal' end
  cell.SlotArt:SetAtlas(atlas)
 end
end

--- Refreshes icon contents (texture, count, name, cooldown) from the action slots.
--- With cooldownsOnly it only updates counts and cooldowns, the only thing that is
--- safe to do in combat.
local function RefreshActions(display, cooldownsOnly)
 if InCombatLockdown() and not cooldownsOnly then return end
 local getTexture = C_ActionBar and C_ActionBar.GetActionTexture or GetActionTexture
 if not getTexture then return end
 for i, cell in ipairs(display.icons) do
  local slot = display.slots[i]
  if not cooldownsOnly then
   cell.actionSlot = slot
   local icon = getTexture(slot)
   cell.hasIcon = safe(icon) and icon ~= nil and icon ~= 0
   cell.icon:SetTexture(cell.hasIcon and icon or nil)
   cell.SlotArt:SetShown(not cell.hasIcon)
   cell.border:SetShown(cell.hasIcon)
   local name
   if C_ActionBar and C_ActionBar.UsesActionText and C_ActionBar.GetActionText then
    local usesText = C_ActionBar.UsesActionText(slot)
    if safe(usesText) and usesText then name = C_ActionBar.GetActionText(slot) end
   end
   cell.Name:SetText(safe(name) and name or '')
   if GameTooltip and GameTooltip:IsOwned(cell) then ShowActionTooltip(cell) end
  end
  local count = cell.hasIcon and C_ActionBar and C_ActionBar.GetActionDisplayCount and C_ActionBar.GetActionDisplayCount(slot)
  cell.count:SetText(safe(count) and count or '')
  local duration = cell.hasIcon and C_ActionBar and C_ActionBar.GetActionCooldownDuration and C_ActionBar.GetActionCooldownDuration(slot)
  if safe(duration) and duration and cell.cooldown.SetCooldownFromDurationObject then
   cell.cooldown:SetCooldownFromDurationObject(duration)
  elseif cell.cooldown.Clear then cell.cooldown:Clear() end
 end
end

--- Applies the "is this flyout the active one" look: full alpha vs. the inactive
--- opacity setting, mouse/drag enablement for Edit Mode, the focus background, and
--- the per-icon glow (combat only).
local function UpdateFocus(display, isActive, opacity, combatFocus)
 local frame = display.frame
 local alpha = (isActive or unlocked) and 1 or opacity
 if frame:GetAlpha() ~= alpha then frame:SetAlpha(alpha) end
 local mouseEnabled = alpha > 0 and not unlocked
 if display.mouseEnabled ~= mouseEnabled then
  for _, cell in ipairs(display.icons) do
   cell:EnableMouse(mouseEnabled)
   if not mouseEnabled then HideActionTooltip(cell) end
  end
  display.mouseEnabled = mouseEnabled
 end
 if frame:IsMouseEnabled() ~= unlocked then frame:EnableMouse(unlocked) end
 if frame.Label:IsShown() ~= unlocked then frame.Label:SetShown(unlocked) end
 local setting = GamepadMainActionBarFrame and GamepadMainActionBarFrame.showHighlight
 local show = isActive and (not safe(setting) or setting ~= false)
 if frame.BackgroundFocus:IsShown() ~= show then frame.BackgroundFocus:SetShown(show) end
 local glow = show and combatFocus or false
 if display.combatGlow ~= glow then
  display.combatGlow = glow
  for _, cell in ipairs(display.icons) do cell.focusGlow:SetShown(glow) end
 end
end

--- Decides whether a side's display should be visible. It shows when Edit Mode is
--- unlocked, when it is the active flyout, in 'always' mode, or in 'afterUse' mode once
--- it has been used. Except for those first three cases, the native bar must also be
--- on page 1/2.
---@param side 'left'|'right'
---@param isActive boolean
---@param prepare boolean  the caller needs the native page even if the display stays hidden
---@return table|nil page  native page unit, nil if the native bar is unavailable
---@return boolean show
local function ResolveVisibility(side, isActive, prepare)
 local mode = Visibility()
 local always = unlocked or isActive or mode == 'always'
 local show = always or (mode == 'afterUse' and revealed[side])
 local page, current
 if (show or prepare) and ns.NativeReady() then page, current = NativePage() end
 show = page and show and (always or IsFlyoutSourcePage(current))
 return page, show and true or false
end

--- Hides a side's display (if it exists) and drops its active styling.
local function HideDisplay(display, opacity)
 if not display then return end
 UpdateFocus(display, false, opacity)
 if display.frame:IsShown() then display.frame:Hide() end
end

--- In combat a display may only be shown/hidden and restyled; contents and position stay as they were.
local function RestyleInCombat(display, side, show, isActive, opacity)
 if not display then return end
 display.frame:SetShown(show)
 UpdateFocus(display, isActive, opacity, combatTap and combatTap.Owns(side))
end

--- Re-reads the native bank for `side` and stores its Page 3 slots on the display,
--- creating the display on first use. Returns the display, or nothing if the bank
--- cannot be read yet.
local function LoadBank(side, page, display)
 local bar, slots = ReadBank(page, side)
 if not bar then return end
 if not display then display = CreateDisplay(side); displays[side] = display end
 display.bar, display.slots = bar, slots
 return display
end

--- Moves and scales the display to its resolved placement, skipping the work if
--- nothing changed. (SavePosition clears display.x/y to force a re-place.)
local function PlaceDisplay(side, display)
 local x, y, scale = ResolvePlacement(side)
 if display.x == x and display.y == y and display.scale == scale then return end
 local frame = display.frame
 frame:SetScale(scale)
 frame:ClearAllPoints()
 frame:SetPoint('CENTER', UIParent, 'BOTTOMLEFT', x / scale, y / scale)
 display.x, display.y, display.scale = x, y, scale
end

--- Central "make this side's display match reality" function. Decides whether the
--- display should be visible (Edit Mode, active, 'always', or 'afterUse' after use,
--- and the native bar is on page 1/2), builds it if needed, positions and paints it.
--- In combat it can only show/hide and restyle; it never touches action contents.
---@param side 'left'|'right'
---@param force boolean|nil   re-read the bank and repaint even if nothing looks changed
---@param prepare boolean|nil build the display even if hidden (so combat holders have one)
RefreshDisplay = function(side, force, prepare)
 local display = displays[side]
 local holder = combatHolders[side]
 prepare = prepare or (holder and holder:GetAttribute('ready'))
 local opacity = ns.Settings().opacity or 1
 local isActive = ActiveSide() == side
 local page, show = ResolveVisibility(side, isActive, prepare)
 if not page or (not show and not prepare) then
  HideDisplay(display, opacity)
  return
 end
 if InCombatLockdown() then
  RestyleInCombat(display, side, show, isActive, opacity)
  return
 end
 -- Rebuild contents when the display is new, about to appear, or the caller insists.
 local rebuild = not display or force or (show and not display.frame:IsShown())
 if rebuild then
  display = LoadBank(side, page, display)
  if not display then return end
 end
 PlaceDisplay(side, display)
 if rebuild then
  Paint(display)
  RefreshActions(display)
 end
 UpdateFocus(display, isActive, opacity)
 if display.frame:IsShown() ~= show then display.frame:SetShown(show) end
end

local function RefreshDisplays(force)
 RefreshDisplay('left', force)
 RefreshDisplay('right', force)
end

--- Hide the native bar's focus highlight while a flyout owns the input, restore it
--- after. Call with the native page to hide, or with nothing to restore.
-- Hide the native bar's focus highlight while a flyout owns the input, restore it after.
local function SetNativeFocus(page)
 local bar = page and page.activeBar
 local focus = safe(bar) and bar and bar.BackgroundFocus
 if not safe(focus) or (focus and focus.IsForbidden and focus:IsForbidden()) then focus = nil end
 if focus == nativeFocus then return end
 if nativeFocus and not (nativeFocus.IsForbidden and nativeFocus:IsForbidden()) then
  local alpha = nativeFocus:GetAlpha()
  if safe(alpha) and alpha == 0 then nativeFocus:SetAlpha(nativeFocusAlpha) end
 end
 nativeFocus, nativeFocusAlpha = nil, nil
 if not focus or not focus.GetAlpha or not focus.SetAlpha then return end
 local alpha = focus:GetAlpha()
 if not safe(alpha) or type(alpha) ~= 'number' then return end
 nativeFocus, nativeFocusAlpha = focus, alpha
 if alpha ~= 0 then focus:SetAlpha(0) end
end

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

--- Builds the secure holder for a side: the frame, eight secure action buttons it
--- clicks, and the invisible click-button the manual "Hold ... in combat" keybinding
--- points at. Links the two holders to each other so only one can be open at a time.
--- Its OnShow/OnHide keep the cosmetic display in step.
local function CreateCombatHolder(side)
 local spec = sides[side]
 local holder = CreateFrame('Frame', spec.combatButton .. 'Owner', UIParent, 'SecureHandlerStateTemplate')
 holder:Hide()
 holder:SetSize(1, 1)
 holder:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', offscreen, offscreen)
 holder:SetAttribute('release', combatRelease)
 holder:SetAttribute('open', combatOpen)
 holder:SetAttribute('_onstate-combat', [[if newstate ~= 'combat' then self:RunAttribute('release') end]])
 RegisterStateDriver(holder, 'combat', ns.combatStateMacro)
 local function Sync(shown)
  local display = displays[side]
  if shown then
   revealed[side] = true
   if display then RefreshActions(display, true) end
   SetNativeFocus(NativePage())
  else
   SetNativeFocus()
  end
  RefreshDisplay(side)
  if not shown and display and ActiveSide() ~= side then
   UpdateFocus(display, false, ns.Settings().opacity or 1)
  end
 end
 holder:SetScript('OnShow', function() Sync(true) end)
 holder:SetScript('OnHide', function() Sync(false) end)
 holder.actions = {}
 for i = 1, #keys do
  local button = CreateFrame('Button', spec.combatButton .. 'Action' .. i, holder, 'SecureActionButtonTemplate')
  button:SetAllPoints(holder)
  button:RegisterForClicks('AnyDown', 'AnyUp')
  button:SetAttribute('type', 'action')
  button:SetAttribute('actionpage', 1)
  button:SetAttribute('useOnKeyDown', true)
  button:EnableMouse(false)
  holder.actions[i] = button
  holder:SetAttribute('button' .. i, button:GetName())
 end
 local bind = CreateFrame('Button', spec.combatButton, UIParent, 'SecureHandlerClickTemplate')
 bind:SetSize(1, 1)
 bind:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', offscreen, offscreen)
 bind:EnableMouse(false)
 bind:RegisterForClicks('AnyDown', 'AnyUp')
 bind:SetFrameRef('holder', holder)
 bind:SetAttribute('_onclick', combatHold)
 holder.bind = bind
 combatHolders[side] = holder
 local other = combatHolders[side == 'left' and 'right' or 'left']
 if other then holder:SetFrameRef('other', other); other:SetFrameRef('other', holder) end
 return holder
end

-- Out of combat: point the combat holders at the current Page 3 slots and arm the sampler.
--- Out of combat, point the combat holders at the current Page 3 slots and arm the
--- CombatTap sampler. Re-run whenever bindings, settings or the bank layout change,
--- because none of this can be edited once combat starts. A holder is only built when
--- its side has a manual hold key bound or combat double-tap is enabled.
local function PrepareCombatBindings()
 if InCombatLockdown() then return end
 local page = ns.NativeReady() and NativePage()
 local bound, holdKeys = {}, {}
 for side, spec in pairs(sides) do
  local first, second
  if GetBindingKey then first, second = GetBindingKey(spec.combatBinding) end
  if safe(first) and type(first) == 'string' and first ~= '' then
   bound[side] = true
   holdKeys[first:match('[^-]+$') or first] = true
  end
  if safe(second) and type(second) == 'string' and second ~= '' then
   bound[side] = true
   holdKeys[second:match('[^-]+$') or second] = true
  end
 end
 local tap = combatTap and combatTap.Enabled()
 for side in pairs(sides) do
  local holder = combatHolders[side]
  local _, slots
  if page and (bound[side] or tap) then _, slots = ReadBank(page, side) end
  if slots then
   holder = holder or CreateCombatHolder(side)
   RefreshDisplay(side, not displays[side], true)
   for i, key in ipairs(keys) do
    holder.actions[i]:SetAttribute('action', slots[i])
    holder:SetAttribute('key' .. i, not holdKeys[key[1]] and key[1] or nil)
   end
  end
  if holder then holder:SetAttribute('ready', slots ~= nil and displays[side] ~= nil) end
 end
 if combatTap then combatTap.Prepare(combatHolders.left, combatHolders.right, TapWindow()) end
end

--- Closes the out-of-combat flyout: clears override bindings, hides the owner, restores the native highlight.
local function Close()
 if not active then return end
 local side = active
 if not InCombatLockdown() then
  ClearOverrideBindings(owner)
  owner:Hide()
 end
 active = nil
 SetNativeFocus()
 RefreshDisplay(side)
end

--- Builds the out-of-combat owner frame and its eight secure action buttons
--- (created once, on first Open). It hides itself on entering combat.
local function CreateOwner()
 owner = CreateFrame('Frame', 'GamepadExtraBarsOwner', UIParent, 'SecureHandlerStateTemplate')
 owner:Hide()
 owner:SetSize(width, height)
 owner:SetAttribute('_onstate-combat', [[
  if newstate == 'combat' then self:ClearBindings(); self:Hide() end
 ]])
 RegisterStateDriver(owner, 'combat', '[combat] combat; peaceful')
 for i, key in ipairs(keys) do
  local button = CreateFrame('Button', 'GamepadExtraBarsAction' .. i, owner, 'SecureActionButtonTemplate')
  buttons[i] = button
  button:SetSize(32, 32)
  button:SetPoint('CENTER', owner, 'CENTER', key[3], key[4] + contentOffsetY)
  button:RegisterForClicks('AnyDown', 'AnyUp')
  button:SetAttribute('type', 'action')
  button:SetAttribute('useOnKeyDown', true)
  button:SetAttribute('actionpage', 1)
  button:EnableMouse(false)
 end
end

--- The native page unit if the flyout may take over input right now, else nil.
--- Refuses when: in combat, Edit Mode unlock is on, another gamepad UI owns the
--- buttons (ns.UIBlocked), a text box has keyboard focus, a shoulder button is held,
--- or the native bar is not on page 1/2.
local function Context()
 if InCombatLockdown() or unlocked or ns.UIBlocked() then return end
 local focus = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
 if not safe(focus) or focus then return end
 if IsKeyDown then
  local lb = IsKeyDown(GAMEPAD_SHOULDER_LEFT or 'PADLSHOULDER')
  local rb = IsKeyDown(GAMEPAD_SHOULDER_RIGHT or 'PADRSHOULDER')
  if not safe(lb) or not safe(rb) or lb or rb then return end
 end
 local page, current = NativePage()
 if IsFlyoutSourcePage(current) then return page end
end

--- True if the bar the native UI currently shows for this side is the standard LT/RT
--- bank (or a stance bar overriding it). Stops the flyout opening over, say, a vehicle bar.
local function BankMatches(page, side)
 local bank = page.activeBar
 if not safe(bank) or not bank or not page.actionBars then return false end
 local standard = page.actionBars[sides[side].bank]
 if bank == standard then return true end
 -- A stance/form bar can replace the native trigger bank on the current page.
 if standard and bank == page.actionBars.stanceBar and bank.IsBarActivelyOverridingActionBar then
  local overriding = bank:IsBarActivelyOverridingActionBar(standard)
  return safe(overriding) and overriding
 end
 return false
end

--- Opens the out-of-combat flyout for `side`: checks nothing is already held, points
--- the owner's buttons at the Page 3 slots, shows the display and installs override
--- bindings. Afterwards it verifies each binding actually took effect (another addon
--- or the user's own bindings could win) and closes again if any did not.
local function Open(side, page)
 if not BankMatches(page, side) then return end
 for _, key in ipairs(keys) do
  if IsKeyDown then
   local down = IsKeyDown(key[1])
   if not safe(down) or down then return end
  end
 end
 local _, slots = ReadBank(page, side)
 if not slots then return end
 if not owner then CreateOwner() end
 local x, y, scale = ResolvePlacement(side)
 owner:SetScale(scale)
 owner:ClearAllPoints()
 owner:SetPoint('CENTER', UIParent, 'BOTTOMLEFT', x / scale, y / scale)
 for i, button in ipairs(buttons) do button:SetAttribute('action', slots[i]) end
 active = side
 owner:Show()
 RefreshDisplay(side, true)
 for i, key in ipairs(keys) do SetOverrideBindingClick(owner, true, key[1], buttons[i]:GetName(), 'LeftButton') end
 if GetBindingAction then
  for i, key in ipairs(keys) do
   local binding = GetBindingAction(key[1], true)
   if not safe(binding) or binding ~= 'CLICK ' .. buttons[i]:GetName() .. ':LeftButton' then Close() return end
  end
 end
 revealed[side] = true
 SetNativeFocus(page)
end

-- The gesture state machine, run from OnUpdate (throttled to ~12 ms).
--
-- Each tick it reads whether LT/RT are down. A "tap" is a press-and-release within
-- the tap window, remembered in tapped/tappedAt. A second press whose start falls
-- within the window measured from the FIRST press's start is a double tap and calls
-- Open. While open, it closes as soon as the trigger is released or context is lost.
--
-- In combat it does nothing but keep the native highlight in step, since the secure
-- holders handle input there.
local elapsed = 0
local function Update(_, dt)
 elapsed = elapsed + dt
 if elapsed < gestureInterval then return end
 elapsed = 0
 if InCombatLockdown() then
  -- The secure holders own input in combat; just keep the native highlight in step.
  if ActiveSide() then SetNativeFocus(NativePage()) end
  return
 end
 if not GamepadMode or not GamepadMode.IsLeftModifierDown or not GamepadMode.IsRightModifierDown then return end
 local left, right = GamepadMode.IsLeftModifierDown(), GamepadMode.IsRightModifierDown()
 if not safe(left) or not safe(right) or (left and right) then
  waitForRelease = true
  ResetGesture(); Close(); return
 end
 local side = left and 'left' or right and 'right' or nil
 if waitForRelease then
  if not side then waitForRelease = false end
  return
 end
 if not active and not pressed and not side and not tapped then return end
 local now = GetTime()
 local tapTime = TapWindow() / 1000
 if tapped and now - tappedAt > tapTime then tapped, tappedAt = nil, nil end
 local page = Context()
 if not page then
  waitForRelease = side ~= nil
  ResetGesture(); Close(); return
 end
 if active then
  if side ~= active or not BankMatches(page, side) then waitForRelease = side ~= nil; ResetGesture(); Close() end
  if active then SetNativeFocus(page) end
  return
 end
 if not side then
  if pressed and now - pressedAt <= tapTime then tapped, tappedAt = pressed, pressedAt end
  pressed, pressedAt = nil, nil
 elseif side ~= pressed then
  local doubleTap = not pressed and tapped == side and now - tappedAt <= tapTime
  pressed, pressedAt = side, now
  tapped, tappedAt = nil, nil
  if doubleTap then Open(side, page) end
 end
end

-- Single frame used for both the OnUpdate poll and the event handler below.
local events = CreateFrame('Frame')
--- Runs the gesture poll only while the native gamepad UI is active; turning it off also resets the gesture.
local function RefreshPolling()
 local enabled = ns.NativeReady()
 events:SetScript('OnUpdate', enabled and Update or nil)
 if not enabled then waitForRelease = true; ResetGesture(); Close() end
end
--- Re-reads icon contents for every visible display. Out of combat it also refreshes
--- hidden ones so they are right when next shown. Cooldowns are all that is refreshed in combat.
local function RefreshAllActions(cooldownsOnly)
 for _, display in pairs(displays) do
  if display.frame:IsShown() or (not cooldownsOnly and not InCombatLockdown()) then
   RefreshActions(display, cooldownsOnly)
  end
 end
end

--- Rebuilds everything from the current native state: polling on/off, displays, and
--- combat holders. With `resetGesture` it also abandons any in-progress double tap and
--- closes the flyout (used when input context is lost: combat starts, zoning).
local function FullRefresh(resetGesture)
 if resetGesture then waitForRelease = true; ResetGesture(); Close() end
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
  if combatTap and combatTap.IsModifierCVar(cvarName) then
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
-- PLAYER_REGEN_ENABLED refresh finishes the lock.
---@param value boolean|nil  true while Edit Mode is open
local function SetUnlocked(value)
 value = value and true or false
 if value == unlocked then return end
 if value and (InCombatLockdown() or not ns.NativeReady()) then return end
 unlocked = value
 if InCombatLockdown() then return end
 if unlocked then
  waitForRelease = true
  ResetGesture()
  Close()
 end
 RefreshDisplays(true)
 if unlocked and not (displays.left and displays.right) then
  unlocked = false
  RefreshDisplays(true)
 end
end

if EditModeManagerFrame then
 EditModeManagerFrame:HookScript('OnShow', function() SetUnlocked(true) end)
 EditModeManagerFrame:HookScript('OnHide', function() SetUnlocked(false) end)
end

--- /extrabars status: prints settings, native UI state, and each side's combat holder and sampler status.
local function Status()
 local settings = ns.Settings()
 ns.Print(('Double-tap window %d ms, visibility %s, scale %.2f, inactive opacity %.2f'):format(TapWindow(), Visibility(), settings.scale or 1, settings.opacity or 1))
 ns.Print('Native gamepad UI ' .. (ns.NativeReady() and 'ready' or 'not active') .. '; active flyout: ' .. (ActiveSide() or 'none'))
 for side, spec in pairs(sides) do
  local holder = combatHolders[side]
  local key = GetBindingKey and GetBindingKey(spec.combatBinding)
  ns.Print(spec.label .. ': combat holder ' .. (holder and holder:GetAttribute('ready') and 'ready' or 'not ready')
   .. (safe(key) and type(key) == 'string' and key ~= '' and (', hold binding ' .. key) or ''))
 end
 if combatTap then combatTap.Status() end
end

-- The slice of this file that Core.lua's slash command calls.
ns.flyout = {
 tapWindow = TapWindow,
 visibility = Visibility,
 refreshAll = RefreshDisplays,
 prepareCombat = PrepareCombatBindings,
 status = Status,
}
