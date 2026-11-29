# Gamepad Bank Swap

One thing: with a bank open on WoW Forever's native Gamepad UI, press the
**face-left** button (X on Steam Deck/Xbox, Square on PlayStation) on the item
under the controller cursor to move it between bag and bank.

- cursor on a bank item: face-left withdraws the stack
- cursor on a backpack item: face-left deposits the stack into the bank tab type you are viewing
- the footer's face-left label changes to "Withdraw stack" / "Deposit stack" while it applies
- bonus: away from the bank, a backpack item with an on-use spell that the native
  Use check rejects (campfires and the like) gets a "Use" action on face-left

It does nothing on locked items, while holding something on the cursor, while a
spell is targeting, with merchant/mail/trade/auction windows open, in combat, or
while dead. Refundable warband-bank items print a message and leave the deposit
to the native confirmation so you do not lose refund eligibility.

No settings, no saved variables, no slash commands.

## Install

```
ln -s "$PWD/gamepad-bank-swap" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-bank-swap"
```
