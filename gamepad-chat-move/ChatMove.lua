-- Gamepad Chat Move: lets the main chat window sit flush against the left and top
-- edges of the screen.
--
-- Background for readers new to WoW addons:
--
-- * Edit Mode is Blizzard's built-in HUD layout editor (Esc > Edit Mode). Each
--   movable HUD piece is an Edit Mode "system"; the main chat window (ChatFrame1)
--   is one.
-- * Each system has a child frame called Selection: the blue box you see and drag
--   in Edit Mode.
-- * Frames are positioned with anchors: SetPoint('TOPLEFT', other, 'TOPLEFT', x, y)
--   pins one corner to another frame's corner, offset by x (+ is right) and
--   y (+ is up).
-- * "Clamped to screen" means the game won't let a frame's clamp rectangle leave
--   the screen.
--
-- Why the chat can't sit flush today (Blizzard_EditMode/Shared/
-- EditModeSystemTemplates.xml, client build 1.60.1): the chat's Selection is
-- anchored 32 px left of and 60 px above the chat frame. Edit Mode uses the
-- Selection both as the clamp rectangle (EditModeSystemMixin:UpdateClampOffsets)
-- and as the edge it snaps to the screen with (EditModeMagnetismManager). So the
-- chat stays at least 32 px from the left and 60 px from the top. The 32 px is room
-- for the chat's button strip (29 px wide + 3 px gap), which the Gamepad UI hides;
-- the tabs only need 35 px on top.
--
-- The fix moves the Selection's top-left corner in to what is actually drawn: the
-- chat background on the left, the top of the tabs above. Clamping, snapping and the
-- Edit Mode box all follow the Selection, so nothing else needs changing. Right and
-- bottom keep Blizzard's offsets. Blizzard never puts the chat's Selection back: the
-- chat's Edit Mode code doesn't override AnchorSelectionFrame, and the base version
-- only recomputes the clamp from wherever the Selection currently is.

-- Left: the chat background starts 2 px left of the frame
-- (FloatingBorderedFrame, Background TOPLEFT x=-2).
local left = -2
-- Top: the background starts 3 px above the frame (Background TOPLEFT y=3), the tab
-- row sits on top of it (FCFDock_SetPrimary: dock BOTTOMLEFT -> Background TOPLEFT)
-- and the tabs are 32 px tall (ChatTabArtTemplate).
local top = 3 + 32

local frame = ChatFrame1
local selection = frame.Selection
-- Point order matters: Edit Mode reads the left/top offsets from point 1 and the
-- right/bottom offsets from point 2 (EditModeSystemMixin:GetLeftOffset etc.), so
-- clear both and add them back in this order.
selection:ClearAllPoints()
selection:SetPoint('TOPLEFT', frame, 'TOPLEFT', left, top)
-- 25 / -32: Blizzard's own right/bottom offsets, unchanged.
selection:SetPoint('BOTTOMRIGHT', frame, 'BOTTOMRIGHT', 25, -32)
-- Edit Mode recomputes the clamp itself whenever it applies a layout; doing it now
-- just means it is right even before that happens.
frame:UpdateClampOffsets()
