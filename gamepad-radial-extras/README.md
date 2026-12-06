# Gamepad: Radial Extras

Adds two wheels to the Gamepad UI's main menu radial (the Menu button):

- **D-pad right: Quick Say.** Eight canned lines. Picking one closes the radial and sends it to instance chat, raid or party when you're in a group, otherwise to say. `%s` in a line becomes your target's name.
- **D-pad down: Emotes.** 21 emotes over three pages, seven per page. The east segment ("More") flips to the next page. This replaces Blizzard's "Toggle Sit" on D-pad down; Sit is the first entry on the Emotes wheel (it also stands you back up).

Both use Blizzard's own radial, the same way its D-pad up "Target Emotes" wheel does, so B goes back to the main menu.

To change the lines or emotes, edit the `quickSay` and `emotes` tables at the top of `RadialExtras.lua`, then `/reload`. Emote tokens are the `EMOTEn_TOKEN` values in Blizzard's `ChatEmoteConstants.lua`.

No saved variables. No slash commands.

## Not yet verified in game

- **Taint.** Our handlers sit in Blizzard's radial tables. After you open one of our wheels, a Blizzard panel opened from the radial could be blocked in combat. To check:
  1. `/console taintLog 1`, then `/reload`.
  2. Out of combat: open a Quick Say or Emotes wheel, press B to go back to the main menu, then enter combat (a target dummy works) and pick Character, Spellbook and Bags from the radial.
  3. Same again, but close the radial and reopen it before entering combat.
  4. Queue for something, hover Group Finder on the radial, then pick another segment in combat.
  5. Look for `ADDON_ACTION_BLOCKED` in BugSack and for `gamepad-radial-extras` in `_forever_/Logs/taint.log`.
- **Say outside instances.** `SendChatMessage` to say may need a hardware event in the open world. If Quick Say does nothing while ungrouped outdoors, that's why. Party, raid and instance chat aren't affected.

## Install

```
ln -s "$PWD/gamepad-radial-extras" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-radial-extras"
```
