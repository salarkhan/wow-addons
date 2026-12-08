# Gamepad: Aura Tooltips

In the native Gamepad UI the game briefly shows a buff or debuff's tooltip next to
its icon when you get it. It also does that every time an aura changes: each
stack gained or lost, each refresh. Auras that change all the time, like the Tauren
racial Plainsrunning (a stack every few seconds while running, refreshed even at max
stacks), keep popping their tooltip.

With this addon:

- New buffs and debuffs still show their tooltip, the same as before (4 seconds,
  up to 3 queued, new debuffs first, nothing while you are browsing your auras).
- Stack changes and refreshes no longer show it, for every buff and debuff.
  `/auratips stacks on` brings them back.
- Auras on a block list never show it. Plainsrunning is on it by default, because
  it is applied again every time you start running.

## How

Blizzard's version (`BuffFrameMixin:Update` in `Blizzard_BuffFrame/BuffFrame.lua`)
queues a tooltip for every added aura and every `updatedAuraInstanceIDs` entry of
`UNIT_AURA`. Editing that queue from an addon would taint the buff frame (and could
break right-click buff cancelling), so the addon turns Blizzard's version off with
its CVar, `GamepadShowAutoAuraTooltip`, and runs the same queue itself with its own
tooltip.

Changing that CVar during play would taint the buff frame too, so the addon only
writes it on logout or `/reload`. That means:

- **After installing, `/reload` once.** Until then the game's own version is still
  on and the addon stays out of the way.
- **`/auratips off` and `/auratips on` finish after a `/reload`.** Off gives you the
  game's own version back (with its stack-change popups).
- **To uninstall,** `/auratips off` and `/reload` first. If you skip that, the
  game's own version stays off until you run
  `/console GamepadShowAutoAuraTooltip 1`.

The game hides some aura details from addons ("secret" values): every aura in
restricted content, and some auras anywhere. Those auras get no tooltip.

## Commands

```
/auratips on|off            this addon's tooltips (after /reload)
/auratips stacks on|off     also on stack changes and refreshes (default off)
/auratips block <id|name>   never show this aura (a shift-clicked spell link works too)
/auratips unblock <id|name>
/auratips auras             your current auras with their spell IDs
/auratips status
```

Blocking by name only matches on a client in the same language; a spell ID works
everywhere. The default Plainsrunning entry is by name (English).

Settings are saved account-wide in `GamepadAuraTooltipsDB`.

## Install

```
ln -s "$PWD/gamepad-aura-tooltips" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-aura-tooltips"
```
