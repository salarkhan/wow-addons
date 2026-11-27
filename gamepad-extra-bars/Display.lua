local _, ns = ...

-- Display.lua: the visual part of a flyout. A plain (insecure) frame per side
-- showing the eight icons, their tooltips, action drag and drop, and dragging the
-- whole flyout in Edit Mode. Purely cosmetic: input is handled by Binder.lua.
--
-- A display object is stored on its side as side.display:
--   frame, icons[1..8]     the frame and its icon cells
--   bar, slots             native bar and the Page 3 slot numbers behind each icon
--   x, y, scale            last placement applied (PlaceDisplay skips no-op moves)
--   mouseEnabled, combatGlow  cached styling state (UpdateFocus)
--
-- Public API (ns.display): ResolvePlacement, Load, Place, Paint, RefreshActions,
-- UpdateFocus, Hide, RestyleInCombat, and the hook slot onMoved(side).

local display = {}
ns.display = display
local safe, native, settings, state = ns.Safe, ns.native, ns.settings, ns.state
local layout, keys = ns.layout, ns.keys
local width, height, contentOffsetY = layout.width, layout.height, layout.contentOffsetY

-- Native atlas art used to paint the icons: dpad slots are square, face buttons circular.
local art = {
 square = {prefix = 'gamepad-actionbar-squareslot-', mask = 'SquareMask', size = 32, border = 'UI-HUD-ActionBar-IconFrame-Border', glow = 'gamepad-actionbar-fx-squareglw', swipe = 'Interface\\Buttons\\WHITE8X8'},
 circle = {prefix = 'gamepad-actionbar-circleslot-', mask = 'CircleMask', size = 30, border = 'gamepad-actionbar-circleslot-iconframe-border', glow = 'gamepad-actionbar-fx-circglw', swipe = 'Interface\\CharacterFrame\\TempPortraitAlphaMask'},
}

-- Hook slot, filled in by Flyout.lua: called after a flyout was dragged and its
-- position saved, so the orchestrator can re-place it.
display.onMoved = nil

--- Where and how big to draw a side's flyout. Uses the saved position (stored as
--- fractions of the screen) or a default left/right of center, then clamps it so the
--- whole frame stays on screen.
---@param side table
---@return number x  center x in UIParent pixels
---@return number y  center y in UIParent pixels
---@return number scale
function display.ResolvePlacement(side)
 local scale = settings.Scale()
 local w, h = UIParent:GetWidth(), UIParent:GetHeight()
 local x, y = settings.Position(side.name)
 if x then x, y = x * w, y * h end
 x = x or w / 2 + side.direction * math.min(w * .24, 245)
 y = y or h * .36
 local halfWidth, halfHeight = math.min(w, width * scale) / 2, math.min(h, height * scale) / 2
 return math.max(halfWidth, math.min(w - halfWidth, x)), math.max(halfHeight, math.min(h - halfHeight, y)), scale
end

--- The action slot behind icon `index` if the user may edit it right now (not in
--- combat, not in Edit Mode, display visible, valid storage slot), else nil.
local function EditableSlot(d, index)
 if InCombatLockdown() or state.unlocked or not d.frame:IsVisible() or not native.Ready() then return end
 local slot = d.slots and d.slots[index]
 if not slot then return end
 if native.IsValidSlot(slot) then return slot end
end

--- Lets icons be dragged onto/off like a normal action bar, out of combat only.
--- Dropping places the cursor's spell in that slot; dragging picks it up, honouring
--- the "lock action bars" setting and its pickup modifier key.
local function EnableDrag(cell, d, index)
 cell:EnableMouse(true)
 cell:RegisterForDrag('LeftButton')
 cell:SetScript('OnReceiveDrag', function()
  local slot = EditableSlot(d, index)
  if not slot or not PlaceAction then return end
  local cursor = GetCursorInfo()
  if safe(cursor) and cursor then PlaceAction(slot) end
 end)
 cell:SetScript('OnDragStart', function()
  local slot = EditableSlot(d, index)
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
local function SavePosition(side, d)
 local frame = d.frame
 local x, y = frame:GetCenter()
 if not x or not y then return end
 local scale = frame:GetScale()
 local w, h = UIParent:GetWidth(), UIParent:GetHeight()
 if w <= 0 or h <= 0 then return end
 if not settings.SavePosition(side.name, x * scale / w, y * scale / h) then return end
 d.x, d.y = nil, nil
end

--- Builds the visual frame for a side: background, an "LT/RT Page 3" label (only
--- shown in Edit Mode) and eight icon cells. Each cell stacks, back to front: shadow,
--- empty-slot art, icon (masked), border, glow, cooldown, stack count and name text.
---@param side table
---@return table display  {frame, icons}
local function CreateDisplay(side)
 local frame = CreateFrame('Frame', 'GamepadExtraBarsDisplay' .. side.label, UIParent)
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
 frame.Label:SetText(side.label .. ' Page 3')
 frame.Label:Hide()
 local d = {frame = frame, icons = {}}
 frame:SetScript('OnDragStart', function(self) if state.unlocked then self:StartMoving() end end)
 frame:SetScript('OnDragStop', function(self)
  self:StopMovingOrSizing()
  SavePosition(side, d)
  display.onMoved(side)
 end)
 for i, icon in ipairs(layout.icons) do
  local cell = CreateFrame('Frame', nil, frame)
  cell:SetPoint('CENTER', frame, 'CENTER', icon.x, icon.y + contentOffsetY)
  EnableDrag(cell, d, i)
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
  d.icons[i] = cell
 end
 return d
end

--- Re-reads the native bank for `side` and stores its Page 3 slots on the side's
--- display, creating the display on first use. Returns the display, or nothing if
--- the bank cannot be read yet.
---@param side table
---@param page table  native page unit
---@return table|nil
function display.Load(side, page)
 local bar, slots = native.ReadBank(page, side.bank, #keys, ns.actionPage)
 if not bar then return end
 local d = side.display
 if not d then d = CreateDisplay(side); side.display = d end
 d.bar, d.slots = bar, slots
 return d
end

--- Moves and scales the side's display to its resolved placement, skipping the
--- work if nothing changed. (SavePosition clears d.x/y to force a re-place.)
---@param side table
function display.Place(side)
 local d = side.display
 local x, y, scale = display.ResolvePlacement(side)
 if d.x == x and d.y == y and d.scale == scale then return end
 local frame = d.frame
 frame:SetScale(scale)
 frame:ClearAllPoints()
 frame:SetPoint('CENTER', UIParent, 'BOTTOMLEFT', x / scale, y / scale)
 d.x, d.y, d.scale = x, y, scale
end

--- Applies the native slot art to each icon. Dpad slots (1-4) use square art, face
--- buttons (5-8) circle art. Static textures are set once (cell.painted); the empty-slot
--- atlas is re-read each time from the native button so it matches the player's theme.
function display.Paint(d)
 for i, cell in ipairs(d.icons) do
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
  cell.SlotArt:SetAtlas(native.SlotAtlas(d.bar, i) or (style.prefix .. layout.icons[i].atlas .. '-normal'))
 end
end

--- Refreshes icon contents (texture, count, name, cooldown) from the action slots.
--- With cooldownsOnly it only updates counts and cooldowns, the only thing that is
--- safe to do in combat.
function display.RefreshActions(d, cooldownsOnly)
 if InCombatLockdown() and not cooldownsOnly then return end
 local getTexture = C_ActionBar and C_ActionBar.GetActionTexture or GetActionTexture
 if not getTexture then return end
 for i, cell in ipairs(d.icons) do
  local slot = d.slots[i]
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
function display.UpdateFocus(d, isActive, opacity, combatFocus)
 local frame = d.frame
 local unlocked = state.unlocked
 local alpha = (isActive or unlocked) and 1 or opacity
 if frame:GetAlpha() ~= alpha then frame:SetAlpha(alpha) end
 local mouseEnabled = alpha > 0 and not unlocked
 if d.mouseEnabled ~= mouseEnabled then
  for _, cell in ipairs(d.icons) do
   cell:EnableMouse(mouseEnabled)
   if not mouseEnabled then HideActionTooltip(cell) end
  end
  d.mouseEnabled = mouseEnabled
 end
 if frame:IsMouseEnabled() ~= unlocked then frame:EnableMouse(unlocked) end
 if frame.Label:IsShown() ~= unlocked then frame.Label:SetShown(unlocked) end
 local show = isActive and native.HighlightEnabled()
 if frame.BackgroundFocus:IsShown() ~= show then frame.BackgroundFocus:SetShown(show) end
 local glow = show and combatFocus or false
 if d.combatGlow ~= glow then
  d.combatGlow = glow
  for _, cell in ipairs(d.icons) do cell.focusGlow:SetShown(glow) end
 end
end

--- Hides a display (if it exists) and drops its active styling.
function display.Hide(d, opacity)
 if not d then return end
 display.UpdateFocus(d, false, opacity)
 if d.frame:IsShown() then d.frame:Hide() end
end

--- In combat a display may only be shown/hidden and restyled; contents and position stay as they were.
function display.RestyleInCombat(d, show, isActive, opacity, combatFocus)
 if not d then return end
 d.frame:SetShown(show)
 display.UpdateFocus(d, isActive, opacity, combatFocus)
end
