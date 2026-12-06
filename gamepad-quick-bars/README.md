# Gamepad Quick Bars

Adds one feature: the LT / RT double-tap **Page 3 flyout** for WoW Forever's native Gamepad UI,
for quick access to another page of the action bar.

Double-tap LT or RT and hold the second press. While held, the dpad and face
buttons fire that trigger's Page 3 slots instead of its normal action bar, and a small
eight-icon flyout shows what they do. Release the trigger and everything goes
back to normal. Works in combat.

Out of combat it only opens while the native bar is on page 1 or 2, LB/RB aren't
held, no menu has the controller cursor, and no text box has focus.

The bank face-left transfer lives in its own addon, gamepad-bank-swap, in this repo.

## Install

Copy or symlink this folder into `Interface/AddOns/`:

```
ln -s "$PWD/gamepad-quick-bars" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-quick-bars"
```

## Putting spells on the flyout

The flyout shows action **page 3** of the LT action bar (left flyout) and RT action bar
(right flyout). Out of combat you can drag spells straight onto the flyout icons
while it is visible (`/quickbars show always` makes that easy), or page the native
bar to page 3 and set them there.

## Combat

Out of combat the addon polls the triggers and uses override bindings. In combat
that is not allowed, so a secure handler samples the physical trigger state from
inside the restricted environment and binds the flyout from there.
`/quickbars status` reports whether the controller state is readable there.

In combat it can't see the native bar's page or menus, so it skips those checks
(a double tap opens Page 3 even if the native bar was paged mid-fight). It is off
while dead, in a vehicle, on an override/possess bar, or in a pet battle. Lots of
target changes or modifier presses during a double tap can shorten the window a
little, because the secure clock ticks on those too.

## Settings

Every setting below is also on the addon's page in **Options > AddOns > Gamepad
Quick Bars**: double-tap speed, always show the extra bars, double tap in combat,
idle opacity, size, and a button to reset positions. A change made there in combat
is saved right away and takes effect for the double tap in combat once combat ends.
The page's **Defaults** button resets just this addon's settings, right away. The
settings don't show up in the Options search box, and if the page is opened for
the first time in combat, its controls appear when combat ends.

## Commands

```
/quickbars tap <100-400>          double-tap window in ms (default 280)
/quickbars show held|always         flyout only while held (default), or always
/quickbars combat on|off          secure double-tap detection in combat (default on;
                                  a change made in combat applies when it ends)
/quickbars opacity <0-1>          alpha of a flyout that is shown but not active
/quickbars scale <0.5-2>
/quickbars reset                  back to default positions
/quickbars status
```

To move the flyouts, open Edit Mode: both flyouts show up with Edit Mode's blue
selection box, whatever the `show` setting, and can be dragged with the mouse.
Closing Edit Mode locks them. Positions are saved as screen fractions, shared
across Edit Mode layouts.

An open flyout follows the native bar's Edit Mode setting **Enable Action Bar
Scaling**: while it is on, the open flyout uses the native bar's larger,
expanded layout. Idle flyouts (`show always`) stay at the normal size, like an
inactive native bar.

With the native bar's Edit Mode setting **Compact** on, the flyout replaces the
native action bar in place: it opens on the action bar's spot, at its scale, with each icon
over the button it stands in for. In compact mode the saved position and
`/quickbars scale` do not apply, and the flyout only shows while open (not in
`show always` or in Edit Mode, where it would cover the native bar).

Settings live in `GamepadQuickBarsDB` (account-wide).
