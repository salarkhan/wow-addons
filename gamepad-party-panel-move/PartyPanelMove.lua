-- Gamepad Party Panel Move: lets the open party/raid manager panel
-- (CompactRaidFrameManager: mode dropdown, ready check, role poll, countdown, raid
-- markers, ping restriction) sit anywhere on screen instead of over the top-left corner.
--
-- Why it can't today (Blizzard_CompactRaidFrames/Mainline/
-- Blizzard_CompactRaidFrameManager.lua, client build 1.60.1): the panel isn't part
-- of Edit Mode (Blizzard's HUD layout editor) and can't be dragged. Opening it
-- (CompactRaidFrameManager_Expand) always pins its top-left corner 140 px down from
-- the screen's top-left (SetPoint('TOPLEFT', UIParent, 'TOPLEFT', 0, -140)), and
-- closing it (CompactRaidFrameManager_Collapse) parks it at x = -200, so only its
-- right edge (and, in the Gamepad UI, its button prompt) shows at the left edge.
--
-- The fix: in Edit Mode a stand-in with Edit Mode's blue selection box shows where
-- the open panel will go and can be dragged with the mouse. Whenever Blizzard
-- positions the panel, this addon moves it: the open panel to that spot, the closed
-- one to that spot's height, still at Blizzard's x of -200 so it stays a strip on
-- the left edge. With no saved spot, nothing is changed.
--
-- None of the frames touched here are protected (frames the game locks against
-- addon changes during combat), so this works in combat too.

local manager = CompactRaidFrameManager
local stand -- the Edit Mode stand-in, built the first time Edit Mode opens
-- True while Place() itself calls SetPoint, so the SetPoint hook below doesn't call
-- Place() again (an infinite loop).
local placing = false

-- Where Blizzard parks the closed panel horizontally (CompactRaidFrameManager_Collapse):
-- all but its right edge off the left side of the screen.
local collapsedX = -200

-- Edit Mode's blue selection box. Blizzard keeps this layout table private
-- (EditModeSystemSelectionLayout in Blizzard_EditMode/Shared/EditModeSystemTemplates.lua),
-- so it is copied here, as in gamepad-quick-bars. Only the look is borrowed:
-- Blizzard's EditModeSystemSelectionTemplate scripts call EditModeManagerFrame:SelectSystem
-- and the parent's OnDragStart, which only work when the parent is a frame Edit Mode
-- itself manages. Ours isn't.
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
--- WoW loads saved variables (see the .toc) after this file runs, so this is nil
--- until then.
local function Saved()
 local db = GamepadPartyPanelMoveDB
 if type(db) == 'table' and type(db.x) == 'number' and type(db.y) == 'number' then return db end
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
--- Blizzard's own position stands.
local function Place()
 if not Saved() then return end
 local x, y = Offsets(manager:GetSize())
 if manager.collapsed then x = collapsedX end
 placing = true
 manager:ClearAllPoints()
 manager:SetPoint('TOPLEFT', UIParent, 'TOPLEFT', x, y)
 placing = false
end

--- Puts the stand-in at the open panel's spot and size.
local function PlaceStand()
 local width, height = manager:GetSize()
 local x, y = Offsets(width, height)
 stand:SetSize(width, height)
 stand:ClearAllPoints()
 stand:SetPoint('TOPLEFT', UIParent, 'TOPLEFT', x, y)
end

--- Saves where the stand-in was dropped, as fractions of the screen.
local function SaveStand()
 local w, h = UIParent:GetWidth(), UIParent:GetHeight()
 GamepadPartyPanelMoveDB = {x = stand:GetLeft() / w, y = (h - stand:GetTop()) / h}
end

--- Builds the Edit Mode stand-in: a selection box the size of the open panel, labeled,
--- draggable with the mouse.
local function CreateStand()
 local frame = CreateFrame('Frame', nil, UIParent)
 frame:SetFrameStrata('HIGH')
 frame:Hide()
 frame:EnableMouse(true)
 frame:SetMovable(true)
 -- We save the spot ourselves; don't let the game also remember where it was dragged.
 frame:SetDontSavePosition(true)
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

-- We hook the panel's SetPoint method instead of CompactRaidFrameManager_Expand. The
-- Gamepad UI's open button (CompactRaidFrameManager_SetupExpandBinding) saved a
-- reference to the original Expand function when it was set up, so a hook on the
-- global name would never run for it. hooksecurefunc runs our function right after
-- Blizzard's SetPoint finishes, without replacing it, so Blizzard's code stays
-- untouched by addon code ("taint", which can block actions the game protects).
-- Expand and Collapse both call SetPoint, so this catches every open and close.
hooksecurefunc(manager, 'SetPoint', function()
 if not placing then Place() end
end)
-- The panel resizes to its contents while open; keep it on screen. HookScript adds
-- to Blizzard's script instead of replacing it, like hooksecurefunc above.
manager:HookScript('OnSizeChanged', Place)

EditModeManagerFrame:HookScript('OnShow', function()
 stand = stand or CreateStand()
 PlaceStand()
 stand:Show()
end)
EditModeManagerFrame:HookScript('OnHide', function()
 if stand then stand:Hide() end
end)

-- WoW only delivers events to frames, so this invisible frame exists just to listen
-- for them. PLAYER_LOGIN: the saved spot has loaded, so apply it. Screen size and UI
-- scale changes: Blizzard doesn't reposition the panel then, so we do, to keep it
-- on screen.
local events = CreateFrame('Frame')
events:RegisterEvent('PLAYER_LOGIN')
events:RegisterEvent('DISPLAY_SIZE_CHANGED')
events:RegisterEvent('UI_SCALE_CHANGED')
events:SetScript('OnEvent', function()
 Place()
 if stand and stand:IsShown() then PlaceStand() end
end)
