# Gamepad: Party Panel Move

Lets you move the party/raid manager panel: the one that opens from the left edge
of the screen while you're in a group, with the Party/Raid dropdown, ready check,
role poll, countdown, raid markers and Restrict Pings To. Blizzard calls it
`CompactRaidFrameManager`.

Blizzard always opens it at the top-left of the screen (140 px down), where it
covers a chat window that sits up there. It isn't part of Edit Mode and can't
be dragged.

To move it, open Edit Mode. A blue box labeled **Party Panel** shows where the
open panel will go. Drag it with the mouse; the spot is saved as soon as you drop
it, separately from Edit Mode's Save/Revert buttons and layouts. It's stored as a
fraction of the screen, shared across characters, and the open panel is always
kept fully on screen.

When closed, the panel stays tucked against the left edge as a thin strip (with
the Gamepad UI's button prompt to open it), but at the same height as the box.
Until you drag the box once, the addon changes nothing.

No slash commands. To go back to Blizzard's position, delete
`GamepadPartyPanelMoveDB` from `WTF/Account/<account>/SavedVariables/gamepad-party-panel-move.lua`.

## Install

```
ln -s "$PWD/gamepad-party-panel-move" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-party-panel-move"
```
