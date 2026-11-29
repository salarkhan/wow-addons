# Native Gamepad UI: what the buttons already do

Reference for choosing input gestures in these addons. Sourced from Blizzard's UI
code for the Forever client: `Gethe/wow-ui-source`, branch `forever`, commit
`d9c22e32cb240afb82bb2ecefbb78ef935333f59` (1.60.1, 71139), which is the same build
`tests/extra-bars/framexml/fetch.sh` pins. Paths below are relative to
`Interface/AddOns/` in that repo. Re-check them after a client update.

Default key bindings for the `GamepadModeInGameCore` context are set by the game
client, not in Lua. The Lua core binding set is empty (`BindingSetFactory.lua`,
`CreateCoreBindingSet`). So "what does button X do by default" is only known from
the on-screen input legend and from in-game checks such as
`/dump GetBindingAction("PADLSTICK")`.

## Key names

From `Blizzard_SharedXML/Shared/GamepadConstants.lua`:

| Constant | Key |
|---|---|
| `GAMEPAD_SHOULDER_LEFT` / `_RIGHT` | `PADLSHOULDER` / `PADRSHOULDER` (LB/RB, L1/R1) |
| `GAMEPAD_TRIGGER_LEFT` / `_RIGHT` | `PADLTRIGGER` / `PADRTRIGGER` (LT/RT, L2/R2) |
| `GAMEPAD_STICK_LEFT_PRESS` / `_RIGHT_PRESS` | `PADLSTICK` / `PADRSTICK` (L3/R3) |
| `GAMEPAD_STICK_LEFT` / `_RIGHT` | `PADLSTICKAXIS` / `PADRSTICKAXIS` (Lua-only stick axis names) |
| face | `PAD1` A (bottom), `PAD2` B (right), `PAD3` X (left), `PAD4` Y (top) |
| dpad | `PADDUP`, `PADDDOWN`, `PADDLEFT`, `PADDRIGHT` |
| menu | `PADBACK`, `PADFORWARD`, `CENTERBUTTON` |

Triggers do not act as keyboard modifiers by default, so a press arrives as the
plain key name. If the player maps a trigger to an emulated modifier
(`GamePadEmulateAlt/Ctrl/Shift` CVars), presses arrive as e.g. `CTRL-PAD1`.
`CombatTap.lua` (`TriggerPrefixes`) handles this.

## Hidden binding actions

These actions are declared with `hidden="true"`, so the keybinding menu never
lists them. They are still ordinary binding names: an addon can point a key at
one with `SetOverrideBinding` (not verified in game).

The default keys are set by the client, so each row says what the key is
inferred from.

| Action | Default key | Does | Source |
|---|---|---|---|
| `GAMEPADLEFTMOD` | `PADLTRIGGER` | trigger action bar switch | names; `HoldBindings.lua` reads it via `IsBindingDown` |
| `GAMEPADRIGHTMOD` | `PADRTRIGGER` | trigger action bar switch | same |
| `GAMEPADLEFTTARGETMODIFIER` | `PADLSHOULDER` | friendly targeting (hostile if swapped) | input legend, `GamepadPersistentInputLegend.lua:329` |
| `GAMEPADRIGHTTARGETMODIFIER` | `PADRSHOULDER` | hostile targeting (friendly if swapped) | input legend, `:330` |
| `TOGGLEPINGSYSTEM` | `PADRSTICK` | ping, hold for the ping wheel | input legend, `:331` |
| `TOGGLEUIFOCUS` | `PADBACK` | focus the UI | legend menu group (`:421`); world map forwards `PADBACK` to `RunBinding("TOGGLEUIFOCUS")` (`Blizzard_WorldMap.lua:1229`, `:1099`) |
| `OPENRADIAL` | `PADFORWARD` | main radial | world map forwards `PADFORWARD` to `RunBinding("OPENRADIAL")` (`Blizzard_WorldMap.lua:1216`, `:1125`) |
| `GAMEPADACTIONBUTTON1` | `PADDLEFT` | active bar slot 1 | slot diagram in `Blizzard_GamepadActionBars/Bindings.xml` |
| `GAMEPADACTIONBUTTON2` | `PADDUP` | slot 2 | same |
| `GAMEPADACTIONBUTTON3` | `PADDRIGHT` | slot 3 | same |
| `GAMEPADACTIONBUTTON4` | `PADDDOWN` | slot 4 | same |
| `GAMEPADACTIONBUTTON5` | `PAD3` | slot 5 | same |
| `GAMEPADACTIONBUTTON6` | `PAD4` | slot 6 | same |
| `GAMEPADACTIONBUTTON7` | `PAD2` | slot 7 | same |
| `GAMEPADACTIONBUTTON8` | `PAD1` | slot 8 | same |
| `INTERACTSOFTTARGET` | unknown | soft-target interact, no auto-attack (`Blizzard_GamepadTargeting/Bindings.xml`) | none in Lua |

All of these except `INTERACTSOFTTARGET` are in the `GamepadModeInGameCore`
context. L3's default, autorun, is `TOGGLEAUTORUN`, a normal (not hidden)
movement binding.

The other hidden actions don't matter here: `TURNORACTION` and
`CAMERAORSELECTORMOVE` (mouse buttons), the `debug="true"` set in
`Blizzard_FrameXML/Bindings_Camelot.xml`, and the login-screen copies in
`Blizzard_GlueXML/Bindings.xml`. Forever is assumed to load
`Bindings_Camelot.xml` because the gamepad addons declare
`AllowLoadGameType: camelot`. No .toc names the file.

To confirm the keys in game (gamepad mode on):

```
/run for _,a in ipairs({"GAMEPADLEFTMOD","GAMEPADRIGHTMOD","GAMEPADLEFTTARGETMODIFIER","GAMEPADRIGHTTARGETMODIFIER","TOGGLEPINGSYSTEM","TOGGLEUIFOCUS","OPENRADIAL","INTERACTSOFTTARGET","TOGGLEAUTORUN"}) do print(a, GetBindingKey(a)) end for i=1,8 do print(i, GetBindingKey("GAMEPADACTIONBUTTON"..i)) end
```

If the gamepad rows print nil, pass `Enum.BindingContext.GamepadModeInGameCore`
as the third argument, as the settings panel does
(`GetBindingKey(action, nil, bindingContext)`).

## Triggers (LT / RT)

- Bound to `GAMEPADLEFTMOD` / `GAMEPADRIGHTMOD` (`Blizzard_Gamepad/Bindings.xml`).
- They switch which action bar is active: LT selects `leftBar`, RT selects `rightBar`,
  both select `bottomBar`, and neither selects `topBar`. An override bar (stance,
  form, targeting) can replace the selected action bar (`PageUnit.lua`,
  `ActionBarModKeyDownStateCheck`).
- `GamepadMode.IsLeftModifierDown()` only reports true while no menu's bindings
  are active (`IsOnlyCoreBindingSetActive`) (`Blizzard_Gamepad/Utility/Bindings/HoldBindings.lua`).
- The dpad and face buttons fire `GAMEPADACTIONBUTTON1..8` on the active bar
  (`Blizzard_GamepadActionBars/Bindings.xml`).

## Shoulders (LB / RB)

- Bound to `GAMEPADLEFTTARGETMODIFIER` / `GAMEPADRIGHTTARGETMODIFIER`. LB is
  friendly targeting and RB is hostile; the `GamepadSwapTargetModifiers` CVar
  swaps them.
- Pressing a shoulder starts targeting: the friendly or hostile targeting bar
  replaces the **top** bar, and `C_GamepadTargeting` turns on with that filter. It
  does this regardless of what the triggers are doing (`HoldBindings.lua`
  `SetTargetModifier`, `TargetActionBars/StaticOverrideActionBar.lua`).
- On release, if nothing marked the press as used, Blizzard tab-targets the
  nearest friend or enemy, gated by the `GamepadTabFriendlyTargetAction` /
  `GamepadTabHostileTargetAction` CVars (`Blizzard_GamepadTargeting/TargetLogic.lua`
  `EndTargeting`).
- LB+RB together is the HUD modifier, which brings up the shortcut actions:
  - dpad right/left: next/previous page
  - dpad up: quest tracker
  - dpad down: chat
  - Y: buffs
  - A: focus target
  - X: sheathe
  - B: bags
  - R3: flip camera
  - L3: center camera
  - right stick: zoom

## Shoulder + trigger chords (LB+LT, RB+RT): taken

`GamepadMainActionBarFrame.PageUnit.LeftClassAction` (LB+LT) and `RightClassAction`
(RB+RT) are hidden buttons (`MainActionBarFrame.xml`, `ClassActionFlyout.lua`).
Each one checks every frame and clicks itself when both buttons are held and no
menu is open. When it fires, it calls `GamepadTargetLogic:ConsumeModifier()` and
`GamepadMode.ResetModifiers()`, which stops the shoulder press from tab-targeting.

| Chord | Used by |
|---|---|
| LB+LT | Druid (forms, flyout 262), Paladin (flyout 270), Hunter/Warlock (pet action flyout) |
| RB+RT | Warrior (stances, flyout 269), Hunter/Warlock (pet spell flyout) |

Sources: `Camelot/ClassSpellFlyout.lua`, `Camelot/PetActionFlyout.lua`,
`Camelot/PetSpellFlyout.lua`.

The radial that opens is a toggle and is steered with the right stick. It closes
on the next gamepad button press but lets that press through (`FlyoutRadial.lua`).

**Decision:** don't use these chords. Five of nine classes collide with the class
radials. Every class collides with the shoulder targeting modifier, which an
addon cannot cancel in combat: secure handler code can't reach `GamepadMode` or
`GamepadTargetLogic`. Both double-tap detectors in extra-bars treat a held
shoulder as "blocked" for this reason.

## Stick clicks (L3 / R3)

- Alone: R3 is ping (`TOGGLEPINGSYSTEM`, fires on release, hold for the ping
  wheel). L3 is autorun. Both come from the input legend
  (`Blizzard_Gamepad/UI/PersistentInputLegend/GamepadPersistentInputLegend.lua`).
- With LB+RB held: R3 flips the camera and L3 centers it.
- In the main radial (`GamepadRadial.lua`), R3 cancels the selection. Edit Mode
  blocks L3 (`ActionBarEditFrame.lua`).
- Trigger + stick click: no Lua code gives it a meaning, so LT+L3 still does
  autorun and RT+R3 still pings. Not verified against client-side defaults.

**Considered and not adopted (2026-11-27):** "hold trigger + click stick" to open
the extra-bars flyout. It would work, but only if the stick click is bound while
the trigger is held, so autorun and ping don't fire too. The double-tap gesture
was kept.

## Menu bindings

- Blizzard menus put their bindings on `UIParent` with priority
  (`SetOverrideBinding(UIParent, true, ...)`, `InputBindingStack/*.lua`).
- A binding group marked `TreatAsCore` (radial popups, the HUD modifier group)
  still counts as "only core bindings active".
- Any other group makes `IsOnlyCoreBindingSetActive()` false. extra-bars uses
  that check (`native.UIBlocked`) to stay out of menus.
