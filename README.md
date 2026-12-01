# wow-addons

Small single-purpose addons for WoW Forever. Each folder is
one addon that does one thing, with its own README.

| Addon | Does |
|---|---|
| `gamepad-quick-bars/` | Double-tap and hold LT or RT for quick access to another page of the action bar (that trigger's Page 3). Works in combat. `/quickbars` |
| `gamepad-bank-swap/` | With a bank open, the face-left button on the selected item moves it between bag and bank. No config. |
| `gamepad-chat-cycle/` | While the chat box has focus, D-pad left/right cycles the chat channel. No config. |

Install any of them by symlinking the folder into `Interface/AddOns/`:

```
ln -s "$PWD/gamepad-quick-bars" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-quick-bars"
ln -s "$PWD/gamepad-bank-swap"  "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-bank-swap"
ln -s "$PWD/gamepad-chat-cycle" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-chat-cycle"
```
