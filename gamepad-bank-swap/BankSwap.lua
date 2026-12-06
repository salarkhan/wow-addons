-- Gamepad Bank Swap: with the bank open, face-left (X / Square) moves the item under
-- the controller cursor between bags and bank.
--
-- While the cursor sits on a bank item, face-left withdraws the stack. On a backpack
-- item with the bank open, it deposits the stack into the bank type being viewed. As a
-- bonus, a backpack item with an on-use spell that Blizzard's own "Use" prompt skips
-- gets a Use action. There is no bulk "Deposit All Materials".
--
-- How it takes over the button without breaking Blizzard's UI (for readers new to
-- WoW addons):
-- * Override binding: a temporary key binding owned by one frame that sits on top of
--   the player's normal bindings. Clearing that frame's overrides gives the key back.
-- * We bind face-left to "click our hidden button". Its OnClick does the move, with
--   the same C_Container.UseContainerItem call a right-click on a bag item uses.
-- * Combat lockdown: in combat the game blocks addons from changing bindings. So the
--   owner is a secure handler frame: code written as strings in its attributes
--   ("snippets") runs in Blizzard's restricted sandbox, which may change bindings even
--   in combat. A state driver (RegisterStateDriver) flips its 'state-combat' attribute
--   when combat starts, and the '_onstate-combat' snippet clears the binding, so
--   face-left goes back to normal.
-- * Taint: values an addon writes into Blizzard's Lua tables are marked as
--   addon-owned, and Blizzard code that later reads them during protected work gets
--   blocked. We only call widget methods (SetPromptText/Show/Hide) on the bag footer's
--   label and never write fields into Blizzard tables.

local function Print(text) print('|cff88ccffGamepad Bank Swap:|r ' .. text) end

-- The face-left key name ("PAD3").
local key = GAMEPAD_FACE_LEFT
-- owner: secure frame that carries the face-left override binding (see the header).
-- click: hidden button the binding clicks; its OnClick does the transfer.
-- Both are created the first time face-left would be useful.
local owner, click
-- When set, we have rewritten the bag footer's face-left label; holds what is needed to undo it.
local promptOverride
-- Seconds between polls, and the time accumulated toward the next one.
local pollInterval = .05
local elapsed = 0
-- True while the face-left binding is currently installed.
local active = false
-- Windows that already use right-click/face-left on bag items; the bonus Use action is
-- off while one is open.
local useBlockingWindows = {'BankFrame', 'GuildBankFrame', 'MerchantFrame', 'MailFrame', 'TradeFrame', 'AuctionFrame', 'AuctionHouseFrame', 'ItemUpgradeFrame', 'ObliterumForgeFrame'}

--- Puts the bag footer's face-left label back how we found it, but only if it still
--- shows our text, so we never clobber someone else's change. Never force-shows it:
--- Blizzard's footer may have hidden that prompt since (e.g. the cursor moved to an
--- empty slot), and showing it would leave a dead label on screen.
local function RestorePrompt()
 local saved = promptOverride
 promptOverride = nil
 if not saved then return end
 local prompt = saved.prompt
 if prompt.ControlDescText.FontString:GetText() ~= saved.label then return end
 prompt:SetPromptText(saved.original)
 if not saved.shown then prompt:Hide() end
 saved.legend:ApplyDefaultPromptPositioning()
end

--- Changes the bag footer's face-left label to `label`. Only matches a prompt with a
--- single button icon, so combinations such as LB+face-left are left alone. Remembers
--- the original so RestorePrompt can undo it. (The bank itself has no gamepad footer
--- on this client, so withdrawing shows no label.)
local function ReplacePrompt(label)
 local footer = ContainerFrameCombinedBags.gamepadFooter
 local legend = footer and footer.inputLegend
 if not legend then RestorePrompt() return end
 for promptKey, prompt in pairs(legend.promptFrames) do
  if promptKey:find(key, 1, true) and #prompt.InputIcons == 1 then
   local saved = promptOverride
   if saved and saved.prompt == prompt and saved.label == label and prompt.ControlDescText.FontString:GetText() == label then
    if not prompt:IsShown() then prompt:Show(); legend:ApplyDefaultPromptPositioning() end
    return
   end
   RestorePrompt()
   promptOverride = {prompt = prompt, legend = legend, original = prompt.ControlDescText.FontString:GetText(), shown = prompt:IsShown(), label = label}
   prompt:SetPromptText(label)
   prompt:Show()
   legend:ApplyDefaultPromptPositioning()
   return
  end
 end
 RestorePrompt()
end

--- True in combat lockdown (addons can't change bindings) or while Blizzard's combat
--- addon restriction is on. We do nothing then.
local function Restricted()
 return InCombatLockdown() or C_RestrictedActions.IsAddOnRestrictionActive(Enum.AddOnRestrictionType.Combat)
end

--- True if `frame` is `parent` or inside it. Walks up at most 30 parents and stops at
--- forbidden frames (Blizzard-only frames that addon code can't read at all).
local function Descendant(frame, parent)
 for _ = 1, 30 do
  if frame == parent then return true end
  if not frame or frame:IsForbidden() then return false end
  frame = frame:GetParent()
 end
 return false
end

--- True if `frame` is shown and both the gamepad's focused window and `button` are inside it.
local function IsFocusedWithin(manager, button, frame)
 return frame:IsShown() and Descendant(manager.focusedFrame, frame) and Descendant(button, frame)
end

--- Item info for a bag slot, or nothing if the slot is empty or the item is locked
--- (mid-move).
local function UnlockedItemInfo(bag, slot)
 local info = C_Container.GetContainerItemInfo(bag, slot)
 if info and not info.isLocked then return info end
end

--- Reads the backpack item under the cursor `button`. Returns bag, slot, info for an
--- unlocked item, otherwise nothing.
local function BackpackItem(button)
 if not button.GetBagID then return end
 local bag, slot = button:GetBagID(), button:GetID()
 if bag < 0 or bag > NUM_TOTAL_BAG_FRAMES or slot < 1 then return end
 local info = UnlockedItemInfo(bag, slot)
 if info then return bag, slot, info end
end

--- The bank type being viewed (Enum.BankType), if the bank is open and usable.
--- GetActiveBankType is nil while the bank panel is hidden.
local function UsableBankType()
 local kind = BankFrame:GetActiveBankType()
 if kind and BankFrame:IsShown() and C_Bank.CanUseBank(kind) then return kind end
end

-- The three cases below each return a "selection" table, or nothing if they do not apply:
--   {bag = number, slot = number, action = 'withdraw'|'deposit'|'use',
--    bankType = Enum.BankType (deposit only)}

--- Case 1: the cursor is on an unlocked item in the open bank, of the bank type being
--- viewed (withdraw).
local function BankSelection(manager, button)
 if not IsFocusedWithin(manager, button, BankFrame) or not button.GetBankType then return end
 local kind = UsableBankType()
 if not kind or button:GetBankType() ~= kind then return end
 local bag, slot = button:GetBankTabID(), button:GetContainerSlotID()
 if slot < 1 or not UnlockedItemInfo(bag, slot) then return end
 return {bag = bag, slot = slot, action = 'withdraw'}
end

--- Case 2: the cursor is on a backpack item and a bank is open (deposit). Applies if
--- the item may go into the bank type being viewed.
local function BackpackDeposit(manager, button)
 if not IsFocusedWithin(manager, button, ContainerFrameCombinedBags) then return end
 local kind = UsableBankType()
 if not kind then return end
 local bag, slot = BackpackItem(button)
 if not bag then return end
 if not C_Bank.IsItemAllowedInBankType(kind, ItemLocation:CreateFromBagAndSlot(bag, slot)) then return end
 return {bag = bag, slot = slot, action = 'deposit', bankType = kind}
end

--- Case 3 (bonus): the cursor is on a backpack item with an on-use spell that
--- Blizzard's bag footer doesn't offer "Use" for. The footer only offers it when
--- C_Item.IsUsableItem is true (Gamepad_IsUseItemActionValid in ContainerFrame.lua);
--- we also skip equippable, readable and lootable items, which have their own actions.
--- Not offered while dead, or while a window that already handles item use is open.
local function BackpackUse(manager, button)
 if UnitIsDeadOrGhost('player') then return end
 if not IsFocusedWithin(manager, button, ContainerFrameCombinedBags) then return end
 for _, name in ipairs(useBlockingWindows) do
  local window = _G[name]
  if window and window:IsShown() then return end
 end
 local bag, slot, info = BackpackItem(button)
 if not bag or info.hasLoot then return end
 if C_Item.IsUsableItem(info.itemID) or C_Item.IsEquippableItem(info.itemID) then return end
 if button:IsReadable() then return end
 local _, spell = C_Item.GetItemSpell(info.itemID)
 if not spell or spell <= 0 then return end
 return {bag = bag, slot = slot, action = 'use'}
end

--- Decides what face-left should do right now: returns a selection table (see above),
--- or nothing when face-left should keep its normal behaviour. Bails when restricted,
--- outside the Gamepad UI, with an item or spell on the cursor, while a spell is
--- targeting, or with no focused button. Tried in order: withdraw, deposit, use.
local function Selection()
 if Restricted() or not InputUtil.IsGamepadUIEnabled() then return end
 if GetCursorInfo() or SpellIsTargeting() then return end
 -- The gamepad UI's focus tracking: isUIFocused is true while the controller cursor
 -- is in a window (rather than controlling your character).
 local manager = GamepadMode.FrameControlsManager
 if manager.isUIFocused ~= true then return end
 local button = SmartNavigation:GetCurrentButton()
 -- Forbidden frames error on any other method call, so check before IsShown.
 if not button or button:IsForbidden() or not button:IsShown() then return end
 return BankSelection(manager, button) or BackpackDeposit(manager, button) or BackpackUse(manager, button)
end

--- OnClick of the hidden button: performs the transfer once per face-left press.
--- Deposits of refundable items into the warband (account) bank are skipped: moving
--- them there ends the refund, and Blizzard shows a warning only when you place the
--- item by hand.
local function Transfer()
 local selection = Selection()
 if not selection then return end
 local bag, slot = selection.bag, selection.slot
 if selection.action == 'deposit' then
  if BankUtil_IsAccountBankDepositRefundable(ItemLocation:CreateFromBagAndSlot(bag, slot)) then
   Print('Refundable item: pick it up (A) and place it in the warband bank to get the refund warning.')
   return
  end
  C_Container.UseContainerItem(bag, slot, nil, selection.bankType, false)
 else
  C_Container.UseContainerItem(bag, slot)
 end
end

-- Snippet "refresh", run on the owner in the restricted sandbox: clears its bindings,
-- then binds face-left to the hidden button when enabled and not in combat.
local refresh = [[
 self:ClearBindings()
 if self:GetAttribute('face-left-enabled') and self:GetAttribute('state-combat') ~= 'combat' then
  self:SetBindingClick(true, self:GetAttribute('face-left-key'), 'GamepadBankSwapAction', 'LeftButton')
 end
]]

--- Builds the secure owner and the hidden click button.
local function Create()
 owner = CreateFrame('Frame', 'GamepadBankSwapControls', UIParent, 'SecureHandlerStateTemplate')
 owner:SetAttribute('face-left-key', key)
 owner:SetAttribute('face-left-enabled', false)
 owner:SetAttribute('refresh', refresh)
 owner:SetAttribute('_onstate-combat', [[if newstate == 'combat' then self:ClearBindings() end]])
 RegisterStateDriver(owner, 'combat', '[combat] combat; peaceful')
 click = CreateFrame('Button', 'GamepadBankSwapAction', UIParent, 'SecureHandlerBaseTemplate')
 -- Invisible 1x1 and off screen, so it is never seen or clicked with the mouse.
 click:SetSize(1, 1)
 click:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', -100, -100)
 click:RegisterForClicks('AnyUp')
 click:SetScript('OnClick', Transfer)
end

-- Bag footer label for each action. Withdraw has none: the bank has no gamepad footer.
local labels = {deposit = 'Deposit stack', use = 'Use'}

--- Re-evaluates everything: figure out what face-left should do, install or remove the
--- binding if that changed (or another addon took the key), and sync the footer label.
--- Runs on a 50 ms poll and on a few events. Returns early when no bag or bank is
--- open and there is nothing to undo, so it is nearly free when idle.
local function Update()
 if not active and not promptOverride and not ContainerFrameCombinedBags:IsShown() and not BankFrame:IsShown() then return end
 -- In combat the state driver has already dropped the binding; just put the label back.
 if Restricted() then RestorePrompt() return end
 local selection = Selection()
 local enabled = selection ~= nil
 if not owner then
  if not enabled then RestorePrompt() return end
  Create()
 end
 local lost = enabled and GetBindingAction(key, true) ~= 'CLICK GamepadBankSwapAction:LeftButton'
 if enabled ~= active or lost then
  owner:SetAttribute('face-left-enabled', enabled)
  owner:Execute("self:RunAttribute('refresh')")
  active = enabled
 end
 local label = enabled and labels[selection.action]
 if label then ReplacePrompt(label) else RestorePrompt() end
end

-- WoW only delivers events to frames, so this invisible frame listens for them and
-- runs the poll. The events release the binding right away (instead of at the next
-- poll) when a spell starts targeting an item or you die or come back to life.
local events = CreateFrame('Frame')
events:RegisterEvent('CURRENT_SPELL_CAST_CHANGED')
events:RegisterEvent('PLAYER_DEAD')
events:RegisterEvent('PLAYER_ALIVE')
events:RegisterEvent('PLAYER_UNGHOST')
events:SetScript('OnEvent', Update)
events:SetScript('OnUpdate', function(_, dt)
 elapsed = elapsed + dt
 if elapsed < pollInterval then return end
 elapsed = 0
 Update()
end)
