-- Gamepad Chat Move: lets the main chat window sit flush against the left and top edges of
-- the screen.
--
-- Why it can't today (Blizzard_EditMode/Shared/EditModeSystemTemplates.xml, 1.60.1):
-- ChatFrame1 is an Edit Mode system whose Selection box is anchored at
-- TOPLEFT (-32, 60) and BOTTOMRIGHT (25, -32) around the frame. Edit Mode uses that
-- box both as the frame's clamp rect (EditModeSystemMixin:UpdateClampOffsets) and
-- for snapping to screen edges (EditModeMagnetismManager, via the Selection's
-- rect and anchor offsets). So the chat text can never get closer than 32 px to the
-- left edge or 60 px to the top. The 32 px is for the button strip, which the
-- native Gamepad UI hides (FloatingChatFrameMixin:InitializeGamepad); the 60 px is
-- more than the tabs need.
--
-- The fix re-anchors the Selection box tight around what is actually drawn: the
-- chat background on the left and the top of the tabs above. Clamping, snapping
-- and the Edit Mode highlight all follow the Selection, so nothing else is hooked.
-- Right and bottom keep Blizzard's offsets. Nothing in Blizzard's code re-anchors
-- the chat frame's Selection after load (only unit frames re-anchor theirs).

-- Left: the background texture starts 2 px left of the frame
-- (FloatingBorderedFrame, Background TOPLEFT x=-2).
local left = -2
-- Top: the background starts 3 px above the frame (Background TOPLEFT y=3), the
-- dock sits on top of it (FCFDock_SetPrimary: dock BOTTOMLEFT -> Background TOPLEFT)
-- and the tabs are 32 px tall (ChatTabArtTemplate).
local top = 3 + 32
-- Right / bottom: Blizzard's own Selection offsets, unchanged.
local right = 25
local bottom = -32

local frame = ChatFrame1
local selection = frame and frame.Selection
if selection then
 -- Point order matters: Edit Mode reads the left/top offsets from point 1 and the
 -- right/bottom offsets from point 2 (EditModeSystemMixin:GetLeftOffset etc.).
 selection:ClearAllPoints()
 selection:SetPoint('TOPLEFT', frame, 'TOPLEFT', left, top)
 selection:SetPoint('BOTTOMRIGHT', frame, 'BOTTOMRIGHT', right, bottom)
 -- Recompute the clamp rect now, before Edit Mode applies the saved layout.
 frame:UpdateClampOffsets()
end
