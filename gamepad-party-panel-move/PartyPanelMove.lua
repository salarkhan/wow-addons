-- Gamepad Party Panel Move: lets the open party/raid manager panel (CompactRaidFrameManager:
-- mode dropdown, ready check, role poll, countdown, raid markers, ping restriction) sit
-- anywhere on screen instead of over the top-left corner.
--
-- Why it can't today (Blizzard_CompactRaidFrames/Mainline/Blizzard_CompactRaidFrameManager.lua,
-- 1.60.1): the panel is not an Edit Mode system and is not movable. Opening it
-- (CompactRaidFrameManager_Expand) always does SetPoint('TOPLEFT', UIParent, 'TOPLEFT', 0, -140),
-- and closing it (CompactRaidFrameManager_Collapse) parks it at x = -200, so only its right
-- edge (and, in the Gamepad UI, its button prompt) shows at the left edge of the screen.
--
-- The fix: in Edit Mode a stand-in with Edit Mode's blue selection box shows where the
-- open panel will go and can be dragged with the mouse. Whenever Blizzard anchors the
-- panel, it is moved: the open panel to that spot, the closed one to that spot's height,
-- still at Blizzard's x of -200 so it stays a strip on the left edge.
-- With no saved spot, nothing is changed.
--
-- The hook is on the panel's SetPoint rather than on CompactRaidFrameManager_Expand,
-- because the Gamepad UI's open binding (CompactRaidFrameManager_SetupExpandBinding)
-- keeps its own reference to the original Expand function, which a global hook would miss.

local manager -- CompactRaidFrameManager, once Blizzard_CompactRaidFrames has loaded
local stand -- the Edit Mode stand-in, built on first use
local placing = false -- true while this addon is anchoring the panel (SetPoint re-enters the hook)
local pending = false -- true when a move was skipped because the panel was protected in combat

-- The panel's size when it cannot be read yet. 222 is its XML width; the height is a
-- typical open height (Blizzard sizes it to its contents in
-- CompactRaidFrameManager_UpdateOptionsFlowContainer).
local fallbackWidth, fallbackHeight = 222, 300

-- Where Blizzard parks the closed panel horizontally (CompactRaidFrameManager_Collapse):
-- all but its right edge off the left side of the screen.
local collapsedX = -200

-- Edit Mode's blue selection box. Blizzard keeps this layout local
-- (EditModeSystemSelectionLayout in Blizzard_EditMode/Shared/EditModeSystemTemplates.lua),
-- so it is copied here, as in gamepad-quick-bars. Only the look is borrowed:
-- EditModeSystemSelectionTemplate calls into EditModeManagerFrame and expects a
-- registered Edit Mode system as its parent.
local selectionLayout = {
 TopRightCorner = {atlas = '%s-NineSlice-Corner', mirrorLayout = true, x = 8, y = 8},
 TopLeftCorner = {atlas = '%s-NineSlice-Corner', mirrorLayout = true, x = -8, y = 8},
 BottomLeftCorner = {atlas = '%s-NineSlice-Corner', mirrorLayout = true, x = -8, y = -8},
 BottomRightCorner = {atlas = '%s-NineSlice-Corner', mirrorLayout = true, x = 8, y = -8},
 TopEdge = {atlas = '_%s-NineSlice-EdgeTop'},
 BottomEdge = {atlas = '_%s-NineSlice-EdgeBottom'},
 LeftEdge = {atlas = '!%s-NineSlice-EdgeLeft'},
 RightEdge = {atlas = '!%s-NineSlice-EdgeRight'},
 Center = {atlas = '%s-NineSlice-Center', x = -8, y = 8, x1 = 8, y1 = -8},
}
local selectionKit = 'editmode-actionbar-highlight'

--- The saved spot as fractions of the screen ({x = left, y = distance from the top}), or nil.
local function Saved()
 local db = GamepadPartyPanelMoveDB
 if type(db) == 'table' and type(db.x) == 'number' and type(db.y) == 'number' then return db end
end

--- The panel's current size, or the fallback size before it has one.
local function PanelSize()
 local w = manager and manager:GetWidth() or 0
 local h = manager and manager:GetHeight() or 0
 return w > 0 and w or fallbackWidth, h > 0 and h or fallbackHeight
end

--- Top-left offsets from UIParent's top-left for a frame of `width` x `height`: the saved
--- spot (or Blizzard's open spot, 0 / -140, when nothing is saved), kept fully on screen.
local function Offsets(width, height)
 local w, h = UIParent:GetWidth(), UIParent:GetHeight()
 local saved = Saved()
 local left = saved and saved.x * w or 0
 local top = saved and saved.y * h or 140
 left = math.max(0, math.min(w - width, left))
 top = math.max(0, math.min(h - height, top))
 return left, -top
end

--- Moves the panel to the saved spot: the open panel to the spot itself, the closed one
--- to the spot's height at Blizzard's closed x. Does nothing when no spot is saved, so
--- Blizzard's own anchors stand.
local function Place()
 if not manager or not Saved() then return end
 if InCombatLockdown() and manager:IsProtected() then
  pending = true
  return
 end
 pending = false
 local width, height = PanelSize()
 local x, y = Offsets(width, height)
 if manager.collapsed then x = collapsedX end
 placing = true
 manager:ClearAllPoints()
 manager:SetPoint('TOPLEFT', UIParent, 'TOPLEFT', x, y)
 placing = false
end

--- Puts the stand-in at the open panel's spot and size.
local function PlaceStand()
 local width, height = PanelSize()
 local x, y = Offsets(width, height)
 stand:SetSize(width, height)
 stand:ClearAllPoints()
 stand:SetPoint('TOPLEFT', UIParent, 'TOPLEFT', x, y)
end

--- Saves where the stand-in was dropped, as fractions of the screen.
local function SaveStand()
 local w, h = UIParent:GetWidth(), UIParent:GetHeight()
 local left, top = stand:GetLeft(), stand:GetTop()
 if not left or not top or w <= 0 or h <= 0 then return end
 GamepadPartyPanelMoveDB = {x = left / w, y = (UIParent:GetTop() - top) / h}
end

--- Builds the Edit Mode stand-in: a selection box the size of the open panel, labeled,
--- draggable with the mouse.
local function CreateStand()
 local frame = CreateFrame('Frame', 'GamepadPartyPanelMoveStandIn', UIParent)
 frame:SetFrameStrata('HIGH')
 frame:Hide()
 frame:EnableMouse(true)
 frame:SetMovable(true)
 frame:SetClampedToScreen(true)
 frame:RegisterForDrag('LeftButton')
 local selection = CreateFrame('Frame', nil, frame, 'NineSliceCodeTemplate')
 selection:SetAllPoints()
 NineSliceUtil.ApplyLayout(selection, selectionLayout, selectionKit)
 local hover = CreateFrame('Frame', nil, selection, 'NineSliceCodeTemplate')
 hover:SetAllPoints()
 hover:SetAlpha(.4)
 hover:Hide()
 NineSliceUtil.ApplyLayout(hover, selectionLayout, selectionKit)
 hover:SetBlendMode('ADD')
 local label = selection:CreateFontString(nil, 'OVERLAY', 'GameFontNormalLarge')
 label:SetPoint('CENTER')
 label:SetText('Party Panel')
 frame:SetScript('OnEnter', function() hover:Show() end)
 frame:SetScript('OnLeave', function() hover:Hide() end)
 frame:SetScript('OnDragStart', function(self) self:StartMoving() end)
 frame:SetScript('OnDragStop', function(self)
  self:StopMovingOrSizing()
  SaveStand()
  PlaceStand()
  Place()
 end)
 return frame
end

local function ShowStand()
 if not manager then return end
 stand = stand or CreateStand()
 PlaceStand()
 stand:Show()
end

local function HideStand()
 if stand then stand:Hide() end
end

--- Installs the hooks once CompactRaidFrameManager exists.
local function Hook()
 if manager or not CompactRaidFrameManager then return end
 manager = CompactRaidFrameManager
 -- Runs after every SetPoint on the panel, including Expand's and Collapse's.
 hooksecurefunc(manager, 'SetPoint', function()
  if not placing then Place() end
 end)
 -- The panel resizes to its contents while open; keep it on screen.
 manager:HookScript('OnSizeChanged', Place)
 if EditModeManagerFrame then
  EditModeManagerFrame:HookScript('OnShow', ShowStand)
  EditModeManagerFrame:HookScript('OnHide', HideStand)
  if EditModeManagerFrame:IsShown() then ShowStand() end
 end
 Place()
end

local events = CreateFrame('Frame')
events:RegisterEvent('ADDON_LOADED')
events:RegisterEvent('PLAYER_REGEN_ENABLED')
events:RegisterEvent('DISPLAY_SIZE_CHANGED')
events:RegisterEvent('UI_SCALE_CHANGED')
events:SetScript('OnEvent', function(_, event)
 if event == 'ADDON_LOADED' then
  Hook()
  Place()
 elseif event == 'PLAYER_REGEN_ENABLED' then
  if pending then Place() end
 else
  Place()
  if stand and stand:IsShown() then PlaceStand() end
 end
end)
Hook()
