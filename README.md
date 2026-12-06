# wow-addons

Small single-purpose addons for WoW Forever. Each folder is
one addon that does one thing, with its own README.

| Addon | Does |
|---|---|
| `gamepad-quick-bars/` | Double-tap and hold LT or RT for quick access to another page of the action bar (that trigger's Page 3). Works in combat. `/quickbars` |
| `gamepad-bank-swap/` | With a bank open, the face-left button on the selected item moves it between bag and bank. No config. |
| `gamepad-chat-cycle/` | While the chat box has focus, D-pad left/right cycles the chat channel. No config. |
| `gamepad-chat-move/` | Lets the main chat window sit flush against the left and top edges of the screen. No config. |
| `gamepad-party-panel-move/` | Lets you move the party/raid manager panel (markers, ready check, pings) by dragging it in Edit Mode. |
| `gamepad-aura-tooltips/` | Stops the Gamepad UI's automatic aura tooltip from popping up on every stack change or refresh, and never shows it for blocked auras (Plainsrunning by default). `/auratips` |
| `gamepad-equipment-sets/` | Fixes the empty equipment set list on the Character frame in the Gamepad UI ([forever-bugs#494](https://github.com/ClassicWoWCommunity/forever-bugs/issues/494)). No config. |
| `gamepad-radial-extras/` | Adds a Quick Say wheel (D-pad right) and an Emotes wheel (D-pad down, replacing Toggle Sit) to the main menu radial. |

Install any of them by symlinking the folder into `Interface/AddOns/`:

```
ln -s "$PWD/gamepad-quick-bars" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-quick-bars"
ln -s "$PWD/gamepad-bank-swap"  "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-bank-swap"
ln -s "$PWD/gamepad-chat-cycle" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-chat-cycle"
ln -s "$PWD/gamepad-equipment-sets" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-equipment-sets"
ln -s "$PWD/gamepad-chat-move" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-chat-move"
ln -s "$PWD/gamepad-aura-tooltips" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-aura-tooltips"
ln -s "$PWD/gamepad-party-panel-move" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-party-panel-move"
ln -s "$PWD/gamepad-radial-extras" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-radial-extras"
```
