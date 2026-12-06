# Gamepad: Equipment Sets

Fixes [forever-bugs#494](https://github.com/ClassicWoWCommunity/forever-bugs/issues/494):
with the native Gamepad UI on, the Character frame's Equipment Manager pane shows
an empty list even though your equipment sets exist (item tooltips still list them).

Blizzard's gamepad setup for that pane re-anchors the set list to
`CharacterFrame.InsetRight`, which the Forever character frame does not have, and
never gives it a width, so the list is 0 px wide and draws nothing. That happens
when the UI loads with the Gamepad UI on, too. The same code
runs when you switch back to mouse and keyboard without a reload, so the list
vanishes there too. This addon puts the list and its scroll bar back on their
original anchors whenever the pane is shown or the interface style changes.

It only acts when the list has the broken single-anchor layout, so the normal
mouse-and-keyboard layout is never touched. Recheck after client patches.

No configuration. No saved variables. No slash commands.

## Install

```
ln -s "$PWD/gamepad-equipment-sets" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-equipment-sets"
```
