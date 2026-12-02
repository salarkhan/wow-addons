-- Gamepad Equipment Sets: puts the equipment set list back on the Character
-- frame's Equipment Manager pane after a Gamepad UI transition hides it.
--
-- The bug (Blizzard_UIPanels_Game/Camelot/PaperDollFrame.lua, 1.60.1): the pane's
-- gamepad Init (and the matching Uninit on the way back to mouse and keyboard) clears
-- the list's anchors and re-anchors only its TOPLEFT, to CharacterFrame.InsetRight,
-- and sets a height. The Forever character frame has no InsetRight, and nothing sets
-- a width, so the list (a clipping ScrollBox with no size of its own) ends up 0 px
-- wide and draws nothing. The sets still exist; tooltips still list them.
--
-- The fix puts the list and its scroll bar back on the anchors from the pane's XML.
-- It only does that when the list has the single-anchor shape the bug leaves
-- behind, so an untouched or later-fixed layout is never moved.

-- Seconds to wait after an interface transition, so Blizzard's own transition
-- handler (another frame, no guaranteed order) has finished first.
local transitionDelay = 0
-- True when a repair was skipped because the list was protected in combat.
local pending = false
-- True once the OnShow hook is installed on the pane.
local hooked = false

--- The Equipment Manager pane, or nil before Blizzard_UIPanels_Game has built it.
local function Pane()
 return PaperDollFrame and PaperDollFrame.EquipmentManagerPane
end

--- True if `scrollBox` carries the broken layout: exactly one anchor (the gamepad
--- Init/Uninit TOPLEFT) where the XML gives it two.
local function Broken(scrollBox)
 return scrollBox:GetNumPoints() == 1
end

--- Restores the XML anchors of the pane's list and scroll bar, if they are broken.
--- Values are copied from the EquipmentManagerPane block of Camelot/PaperDollFrame.xml.
local function Repair()
 local pane = Pane()
 local scrollBox = pane and pane.ScrollBox
 local scrollBar = pane and pane.ScrollBar
 if not scrollBox or not scrollBar or not Broken(scrollBox) then return end
 if InCombatLockdown() and (scrollBox:IsProtected() or scrollBar:IsProtected()) then
  pending = true
  return
 end
 pending = false
 scrollBox:ClearAllPoints()
 scrollBox:SetPoint('TOPLEFT', pane, 'TOPLEFT', 5, -8)
 scrollBox:SetPoint('BOTTOMRIGHT', pane, 'BOTTOMRIGHT', -20, 105)
 scrollBar:ClearAllPoints()
 scrollBar:SetPoint('TOPLEFT', scrollBox, 'TOPRIGHT', -5, -12)
 scrollBar:SetPoint('BOTTOMLEFT', scrollBox, 'BOTTOMRIGHT', 0, 0)
end

--- Hooks the pane's OnShow once the pane exists, and repairs right away.
local function Hook()
 if hooked then return end
 local pane = Pane()
 if not pane then return end
 pane:HookScript('OnShow', Repair)
 hooked = true
 Repair()
end

local events = CreateFrame('Frame')
events:RegisterEvent('PLAYER_LOGIN')
events:RegisterEvent('ADDON_LOADED')
events:RegisterEvent('INPUT_DEVICE_INTERFACE_TRANSITION')
events:RegisterEvent('PLAYER_REGEN_ENABLED')
events:SetScript('OnEvent', function(_, event)
 if event == 'INPUT_DEVICE_INTERFACE_TRANSITION' then
  C_Timer.After(transitionDelay, Repair)
 elseif event == 'PLAYER_REGEN_ENABLED' then
  if pending then Repair() end
 else
  Hook()
 end
end)
Hook()
