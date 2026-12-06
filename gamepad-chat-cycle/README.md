# Gamepad: Chat Cycle

While the chat edit box has focus on the native Gamepad UI, D-pad left and right cycle the chat channel: Say, Yell, then Guild, Party, Raid and Instance when they apply, then your joined numbered channels (disabled ones are skipped). A "Switch Channel" prompt appears next to the native footer legend while the binding is live.

The draft text, caret and focus are left alone. Bindings are dropped in combat (the D-pad does its normal thing) and come back automatically after combat while the chat box is focused.

No configuration. No saved variables. No slash commands.

## Install

```
ln -s "$PWD/gamepad-chat-cycle" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-chat-cycle"
```
