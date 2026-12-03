# Gamepad: Chat Move

Lets the main chat window sit flush against the left and top edges of the screen.

Edit Mode keeps the chat window 32 px from the left edge and 60 px from the top,
because it uses the chat's Edit Mode selection box (which leaves room for the
button strip and more than the tabs need) as the edge that must stay on screen
and as the edge it snaps with. This addon tightens that box to what is actually
drawn: the chat background on the left and the top of the tabs above. Clamping,
snapping and the Edit Mode highlight all follow it. Right and bottom are unchanged.

With mouse and keyboard, the button strip moves to the right side of the chat when
the window is against the left edge (Blizzard's own behavior). The native Gamepad
UI hides the strip.

Move the chat in Edit Mode as usual; the position is saved by Edit Mode.

No configuration. No saved variables. No slash commands.

## Install

```
ln -s "$PWD/gamepad-chat-move" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-chat-move"
```
