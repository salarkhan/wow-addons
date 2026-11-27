# Gamepad Extra Bars

Adds one feature: the LT / RT double-tap **Page 3 flyout** for WoW Forever's native Gamepad UI.

Double-tap LT or RT and hold the second press. While held, the dpad and face
buttons fire that trigger's Page 3 slots instead of its normal bank, and a small
eight-icon flyout shows what they do. Release the trigger and everything goes
back to normal. Works in combat.

The bank X transfer lives in its own addon, gamepad-bank-swap, in this repo.

## Install

Copy or symlink this folder into `Interface/AddOns/`:

```
ln -s "$PWD/gamepad-extra-bars" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-extra-bars"
```

## Putting spells on the flyout

The flyout shows action **page 3** of the LT bank (left flyout) and RT bank
(right flyout). Out of combat you can drag spells straight onto the flyout icons
while it is visible (`/extrabars show always` makes that easy), or page the native
bar to page 3 and set them there.

## Combat

Out of combat the addon polls the triggers and uses override bindings. In combat
that is not allowed, so a secure handler samples the physical trigger state from
inside the restricted environment and binds the flyout from there. If the client
does not expose controller state to secure code, `/extrabars status` will say
"physical input unavailable"; in that case bind **Hold LT Page 3 flyout in combat**
/ **Hold RT ...** under Key Bindings > Gamepad Extra Bars to a spare button and hold
that instead.

## Commands

```
/extrabars tap <100-400>          double-tap window in ms (default 280)
/extrabars show held|afterUse|always
/extrabars combat on|off          secure double-tap detection in combat (default on)
/extrabars opacity <0-1>          alpha of a flyout that is shown but not active
/extrabars scale <0.5-2>
/extrabars reset                  back to default positions
/extrabars status
```

To move the flyouts, open Edit Mode: both flyouts show up and can be dragged
with the mouse. Closing Edit Mode locks them. Positions are saved as screen
fractions, shared across Edit Mode layouts.

Settings live in `GamepadExtraBarsDB` (account-wide).
