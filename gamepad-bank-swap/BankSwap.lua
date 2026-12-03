-- Gamepad Bank Swap: contextual face-left while banking.
--
-- While the controller cursor sits on a bank item, face-left withdraws the stack. On a
-- backpack item with the bank open, face-left deposits the stack into the active bank
-- type. As a third case, a backpack item with an on-use spell that the native
-- Use check rejects gets a Use action. There is no bulk "Deposit All Materials".
--
-- The binding is owned by a secure state handler and points at a hidden button
-- whose click calls the native transfer API exactly once per press. A combat
-- state driver clears the binding in combat.

-- Helpers. "Secret" values are ones the client hides from addons in combat; any
-- comparison on them errors, so every API result is checked before it is used.
--- True if `value` is a secret value.
local function Secret(value) return issecretvalue and issecretvalue(value) or false end
--- True only for a real, non-NaN number (and not secret).
local function FiniteNumber(value) return not Secret(value) and type(value) == 'number' and value == value end
--- Chat print with this addon's prefix.
local function Print(text) print('|cff88ccffGamepad Bank Swap:|r ' .. tostring(text)) end
-- owner  secure frame that carries the face-left binding
-- click  hidden secure button the binding clicks; its OnClick does the transfer
-- key   the face-left binding name
local owner, click, key
-- Anchor for the invisible 1x1 secure frames: off-screen so they are never seen or clicked.
local offscreen = -100
-- When set, we have rewritten the native footer's face-left label; holds what is needed to undo it.
local promptOverride
-- Seconds between polls, and the time accumulated toward the next one.
local pollInterval = .05
local elapsed = 0
-- True while the face-left binding is currently installed.
local active = false
-- Windows that already use right-click/face-left on bag items; the 'Use' action is suppressed while one is open.
local useBlockingWindows = {'BankFrame', 'GuildBankFrame', 'MerchantFrame', 'MailFrame', 'TradeFrame', 'AuctionFrame', 'AuctionHouseFrame', 'ItemUpgradeFrame', 'ObliterumForgeFrame'}

-- Presentation only: swap the native footer's face-left label, never its binding tables.
--- Puts the native footer's face-left label back how we found it (text and visibility), but
--- only if it still shows our text, so we never clobber someone else's change.
--- Presentation only: it never touches the native binding tables.
local function RestorePrompt()
 local saved = promptOverride
 promptOverride = nil
 if not saved then return end
 local text = saved.prompt.ControlDescText.FontString
 if text:GetText() == saved.label then
  saved.prompt:SetPromptText(saved.original)
  saved.prompt:SetShown(saved.shown)
  saved.legend:ApplyDefaultPromptPositioning()
 end
end

--- Changes the label of the footer prompt for the binding `input` (e.g. face-left) to `label`, on the
--- footer of `frame`. Only matches a prompt with a single icon, so combinations such
--- as LB+face-left are left alone. Remembers the original so RestorePrompt can undo it.
---@param frame table  frame that owns a gamepadFooter (the bank or the bags)
---@param input string  binding name to look for, e.g. 'PAD3'
---@param label string
local function ReplacePrompt(frame, input, label)
 local footer = frame and frame.gamepadFooter
 local legend = footer and footer.inputLegend
 if not legend or not legend.promptFrames or not legend.ApplyDefaultPromptPositioning then RestorePrompt() return end
 for promptKey, prompt in pairs(legend.promptFrames) do
  -- A single icon excludes combinations such as LB+face-left. Read the native cache only.
  if type(promptKey) == 'string' and promptKey:find(input, 1, true) and prompt.InputIcons and #prompt.InputIcons == 1 and prompt.ControlDescText and prompt.ControlDescText.FontString and prompt.SetPromptText then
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

--- True when addons are restricted right now (combat, or the combat add-on
--- restriction is active or unreadable). We do nothing while restricted.
local function Restricted()
 if InCombatLockdown() then return true end
 if C_RestrictedActions and C_RestrictedActions.IsAddOnRestrictionActive and Enum and Enum.AddOnRestrictionType then
  local value = C_RestrictedActions.IsAddOnRestrictionActive(Enum.AddOnRestrictionType.Combat)
  return Secret(value) or value
 end
 return false
end

--- True if `frame` is `parent` or inside it. Walks up at most 30 parents and bails on forbidden frames.
local function Descendant(frame, parent)
 for _ = 1, 30 do
  if frame == parent then return true end
  if not frame or not frame.GetParent or (frame.IsForbidden and frame:IsForbidden()) then return false end
  frame = frame:GetParent()
 end
 return false
end

--- True if `frame` is shown and both the UI's focused frame and `button` are inside it.
local function IsFocusedWithin(manager, button, frame)
 return frame and frame:IsShown() and Descendant(manager.focusedFrame, frame) and Descendant(button, frame)
end

--- Item info for a bag slot, or nothing if the slot is empty, the item is locked, or
--- the data is unusable.
local function UnlockedItemInfo(bag, slot)
 local info = C_Container.GetContainerItemInfo(bag, slot)
 if not info or Secret(info.isLocked) or info.isLocked or not FiniteNumber(info.itemID) then return end
 return info
end

--- Reads the backpack item under the cursor `button`. Returns bag, slot, info for a
--- valid, unlocked item, otherwise nothing.
---@return number|nil bag
---@return number|nil slot
---@return table|nil info  C_Container item info
local function BackpackItem(button)
 if not button.GetBagID or not button.GetID then return end
 local bag, slot = button:GetBagID(), button:GetID()
 local maxBag = NUM_TOTAL_BAG_FRAMES or NUM_BAG_SLOTS or 4
 if not FiniteNumber(bag) or bag < 0 or bag > maxBag or not FiniteNumber(slot) or slot < 1 then return end
 local info = UnlockedItemInfo(bag, slot)
 if not info then return end
 return bag, slot, info
end

-- The three cases below each return a "selection" table, or nothing if they do not apply:
--   {bag = number, slot = number, action = 'withdraw'|'deposit'|'use',
--    frame = the frame whose footer shows the label, bankType = Enum.BankType (deposit only)}

--- Case 1: the cursor is on an item in the open bank (withdraw). Does not apply if the
--- item is locked, the bank is unusable, or the button belongs to a different bank type.
local function BankSelection(manager, button)
 if not BankFrame or not BankFrame.GetActiveBankType or not C_Bank or not C_Bank.CanUseBank then return end
 if not IsFocusedWithin(manager, button, BankFrame) then return end
 if not button.GetBankTabID or not button.GetContainerSlotID or not button.GetBankType then return end
 local kind = BankFrame:GetActiveBankType()
 local buttonKind = button:GetBankType()
 if Secret(kind) or Secret(buttonKind) or kind == nil or buttonKind ~= kind then return end
 local available = C_Bank.CanUseBank(kind)
 if Secret(available) or not available then return end
 local bag, slot = button:GetBankTabID(), button:GetContainerSlotID()
 if not FiniteNumber(bag) or not FiniteNumber(slot) or slot < 1 then return end
 if not UnlockedItemInfo(bag, slot) then return end
 return {bag = bag, slot = slot, action = 'withdraw', frame = BankFrame}
end

--- Case 2: the cursor is on a backpack item and a bank is open (deposit). Applies if
--- the item may go into the bank type being viewed.
local function BackpackDeposit(manager, button)
 local frame = ContainerFrameCombinedBags
 if not IsFocusedWithin(manager, button, frame) then return end
 if not BankFrame or not BankFrame:IsShown() or not BankFrame.GetActiveBankType then return end
 if not C_Bank or not C_Bank.CanUseBank or not C_Bank.IsItemAllowedInBankType or not ItemLocation then return end
 local kind = BankFrame:GetActiveBankType()
 if Secret(kind) or kind == nil then return end
 local available = C_Bank.CanUseBank(kind)
 if Secret(available) or not available then return end
 local bag, slot = BackpackItem(button)
 if not bag then return end
 local allowed = C_Bank.IsItemAllowedInBankType(kind, ItemLocation:CreateFromBagAndSlot(bag, slot))
 if Secret(allowed) or allowed ~= true then return end
 return {bag = bag, slot = slot, action = 'deposit', frame = frame, bankType = kind}
end

--- Case 3 (bonus): the cursor is on a backpack item with an on-use spell that the
--- native Use check rejects (the item is not "usable", not equippable, not readable).
--- Not offered while dead, or while a window that already handles item use is open.
local function BackpackUse(manager, button)
 local dead = UnitIsDeadOrGhost and UnitIsDeadOrGhost('player')
 if Secret(dead) or dead then return end
 local frame = ContainerFrameCombinedBags
 if not IsFocusedWithin(manager, button, frame) then return end
 for _, name in ipairs(useBlockingWindows) do
  local window = _G[name]
  if window and window:IsShown() then return end
 end
 if not C_Item or not C_Item.IsUsableItem or not C_Item.IsEquippableItem or not C_Item.GetItemSpell then return end
 local bag, slot, info = BackpackItem(button)
 if not bag then return end
 if Secret(info.hasLoot) or info.hasLoot then return end
 local usable = C_Item.IsUsableItem(info.itemID)
 if Secret(usable) or usable ~= false then return end -- Native Use already handles true.
 local equippable = C_Item.IsEquippableItem(info.itemID)
 if Secret(equippable) or equippable ~= false then return end
 if button.IsReadable then
  local ok, readable = pcall(button.IsReadable, button)
  if not ok or Secret(readable) or readable then return end
 end
 local _, spell = C_Item.GetItemSpell(info.itemID)
 if not FiniteNumber(spell) or spell <= 0 then return end
 return {bag = bag, slot = slot, action = 'use', frame = frame}
end

--- Decides what face-left should do right now: returns a selection table (see above), or
--- nothing when face-left should keep its native behaviour. Bails on restricted state,
--- non-gamepad input, an item or spell on the cursor, spell targeting, or no focused
--- UI button. Tried in order: withdraw, deposit, use.
---@return table|nil selection
local function Selection()
 if Restricted() then return end
 local style = C_CVar and C_CVar.GetCVar('InputDeviceInterfaceStyle')
 if Secret(style) or tonumber(style) ~= 1 then return end
 if not C_Container or not C_Container.UseContainerItem then return end
 if GetCursorInfo and GetCursorInfo() then return end
 if SpellIsTargeting then
  local targeting = SpellIsTargeting()
  if Secret(targeting) or targeting then return end
 end
 local manager = GamepadMode and GamepadMode.FrameControlsManager
 if not manager or manager.isUIFocused ~= true then return end
 local button = SmartNavigation and SmartNavigation.GetCurrentButton and SmartNavigation:GetCurrentButton()
 -- Forbidden (Blizzard-only) frames error on any other method call, so check before IsShown.
 if not button or (button.IsForbidden and button:IsForbidden()) or not button:IsShown() then return end
 return BankSelection(manager, button) or BackpackDeposit(manager, button) or BackpackUse(manager, button)
end

--- OnClick of the hidden button: performs the transfer once per face-left press. Deposits
--- into the warband (account) bank are skipped for refundable items so the native
--- confirmation can protect refund eligibility.
local function Transfer()
 local selection = Selection()
 if not selection then return end
 local bag, slot = selection.bag, selection.slot
 -- Same native transfer/use API, invoked once by the user's face-left press only.
 if selection.action == 'deposit' then
  if Enum and Enum.BankType and selection.bankType == Enum.BankType.Account then
   local location = ItemLocation:CreateFromBagAndSlot(bag, slot)
   local refundable = not C_Item or not C_Item.CanBeRefunded or C_Item.CanBeRefunded(location)
   if Secret(refundable) or refundable then Print('Use the native bank confirmation to deposit this refundable item.') return end
  end
  C_Container.UseContainerItem(bag, slot, nil, selection.bankType, false)
 else
  C_Container.UseContainerItem(bag, slot)
 end
end

-- Restricted snippet "refresh", run on the owner: clears bindings, then rebinds face-left to
-- the hidden button when enabled and not in combat.
local refresh = [[
 self:ClearBindings()
 if self:GetAttribute('face-left-enabled') and self:GetAttribute('state-combat') ~= 'combat' then
  self:SetBindingClick(true, self:GetAttribute('face-left-key'), 'GamepadBankSwapAction', 'LeftButton')
 end
]]

--- Builds the secure owner and the hidden click button (once, the first time face-left
--- would be useful). Returns false if the face-left binding name cannot be determined.
local function Create()
 key = GAMEPAD_FACE_LEFT or 'PAD3'
 if Secret(key) or type(key) ~= 'string' then return false end
 owner = CreateFrame('Frame', 'GamepadBankSwapControls', UIParent, 'SecureHandlerStateTemplate')
 owner:SetSize(1, 1)
 owner:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', offscreen, offscreen)
 owner:EnableMouse(false)
 owner:SetAttribute('face-left-key', key)
 owner:SetAttribute('face-left-enabled', false)
 owner:SetAttribute('refresh', refresh)
 owner:SetAttribute('_onstate-combat', [[if newstate == 'combat' then self:ClearBindings() end]])
 RegisterStateDriver(owner, 'combat', '[combat] combat; peaceful')
 click = CreateFrame('Button', 'GamepadBankSwapAction', UIParent, 'SecureHandlerBaseTemplate')
 click:SetSize(1, 1)
 click:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', offscreen, offscreen)
 click:RegisterForClicks('AnyUp')
 click:SetScript('OnClick', Transfer)
 return true
end

-- Footer text shown for each action.
local labels = {withdraw = 'Withdraw stack', deposit = 'Deposit stack', use = 'Use'}

--- Re-evaluates everything: figure out what face-left should do, install or remove the
--- binding if that changed (or another addon stole it), and sync the footer label.
--- Runs on a 50 ms poll and on a few events. Returns early when no bag or bank is
--- open and there is nothing to restore, so it is nearly free when idle.
local function Update()
 local bags = ContainerFrameCombinedBags
 if not active and not promptOverride and not (bags and bags:IsShown()) and not (BankFrame and BankFrame:IsShown()) then return end
 if Restricted() then return end
 local selection = Selection()
 local enabled = selection ~= nil
 if not owner then
  if not enabled or not Create() then RestorePrompt() return end
 end
 local binding = enabled and GetBindingAction and GetBindingAction(key, true)
 local lost = enabled and GetBindingAction and (Secret(binding) or binding ~= 'CLICK GamepadBankSwapAction:LeftButton')
 if enabled ~= active or lost then
  owner:SetAttribute('face-left-enabled', enabled)
  owner:Execute("self:RunAttribute('refresh')")
  active = enabled
 end
 if enabled then
  ReplacePrompt(selection.frame, key, labels[selection.action] or labels.withdraw)
 else
  RestorePrompt()
 end
end

local events = CreateFrame('Frame')
-- Release the override right away when a spell starts targeting an item.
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
