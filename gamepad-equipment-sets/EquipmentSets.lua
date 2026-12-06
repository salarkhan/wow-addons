-- Gamepad Equipment Sets: puts the equipment set list back on the Character
-- frame's Equipment Manager pane in the Gamepad UI.
--
-- The bug (Blizzard_UIPanels_Game/Camelot/PaperDollFrame.lua, client build 1.60.1):
-- when the Gamepad UI sets up the pane (and when it undoes that on the way back to
-- mouse and keyboard), it clears the list's anchors (the points that pin a frame's
-- corners to other frames) and pins only its top-left corner, to
-- CharacterFrame.InsetRight, plus a height. The Forever character frame has no
-- InsetRight, and nothing sets a width, so the list ends up 0 px wide. It clips
-- anything outside itself, so it draws nothing. The sets still exist; item tooltips
-- still list them. Blizzard also runs that gamepad setup once when the UI loads with
-- the Gamepad UI already on, so the list is broken from login, not just after
-- switching.
--
-- The fix pins the list and its scroll bar back where the pane's XML puts them.
-- It only acts when the list has exactly one anchor, the shape the bug leaves;
-- Blizzard's normal layout (two anchors) is left alone. A future Blizzard fix that
-- still uses one anchor plus an explicit size would get overwritten, so recheck
-- after client patches.

local pane = PaperDollFrame.EquipmentManagerPane

--- Restores the XML anchors of the pane's list and scroll bar, if they are broken.
--- Values are copied from the EquipmentManagerPane block of Camelot/PaperDollFrame.xml.
local function Repair()
 local scrollBox, scrollBar = pane.ScrollBox, pane.ScrollBar
 if scrollBox:GetNumPoints() ~= 1 then return end
 scrollBox:ClearAllPoints()
 scrollBox:SetPoint('TOPLEFT', pane, 'TOPLEFT', 5, -8)
 scrollBox:SetPoint('BOTTOMRIGHT', pane, 'BOTTOMRIGHT', -20, 105)
 scrollBar:ClearAllPoints()
 scrollBar:SetPoint('TOPLEFT', scrollBox, 'TOPRIGHT', -5, -12)
 scrollBar:SetPoint('BOTTOMLEFT', scrollBox, 'BOTTOMRIGHT', 0, 0)
end

-- Safety net: check again whenever the pane opens. HookScript adds our function
-- after Blizzard's own OnShow script instead of replacing it (SetScript would), so
-- Blizzard's code keeps running untouched by addon code.
pane:HookScript('OnShow', Repair)

-- WoW only delivers events to frames, so this invisible frame exists just to
-- listen for them. INPUT_DEVICE_INTERFACE_TRANSITION fires when you switch between
-- the Gamepad UI and mouse and keyboard. Blizzard re-anchors the list in its own
-- handler for the same event, and WoW doesn't guarantee which handler runs first,
-- so C_Timer.After(0, ...) runs Repair on the next screen refresh, after Blizzard's.
local events = CreateFrame('Frame')
events:RegisterEvent('INPUT_DEVICE_INTERFACE_TRANSITION')
events:SetScript('OnEvent', function() C_Timer.After(0, Repair) end)

-- The Blizzard UI has already loaded (and maybe already broken the list) by the
-- time this addon runs.
Repair()
