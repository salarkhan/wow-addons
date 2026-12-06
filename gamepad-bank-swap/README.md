# Gamepad Bank Swap

One thing: with a bank open on WoW Forever's native Gamepad UI, press the
**face-left** button (X on Steam Deck/Xbox, Square on PlayStation) on the item
under the controller cursor to move it between bag and bank.

- cursor on a bank item: face-left withdraws the stack
- cursor on a backpack item: face-left deposits the stack into the bank tab type you are viewing
- while depositing, the bag footer's face-left label changes to "Deposit stack" (the
  bank has no gamepad footer, so withdrawing shows no label)
- bonus: away from the bank, a backpack item with an on-use spell that the native
  footer doesn't offer "Use" for gets a "Use" action on face-left

It does nothing on locked items, with an item or spell on the cursor, while a spell
is targeting, or in combat. The bonus Use action is also off while dead or while a
bank, guild bank, merchant, mail, trade, auction or item upgrade window is open.
Refundable items aren't deposited into the warband bank (that ends the refund);
pick them up and place them by hand to get Blizzard's refund warning.

No settings, no saved variables, no slash commands.

## Install

```
ln -s "$PWD/gamepad-bank-swap" "/Applications/World of Warcraft/_forever_/Interface/AddOns/gamepad-bank-swap"
```
