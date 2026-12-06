-- Gamepad Chat Cycle: D-pad left/right cycles the chat channel while the chat
-- box has focus.
--
-- How it takes over the D-pad without breaking Blizzard's UI (for readers new to
-- WoW addons):
-- * Override binding: a temporary key binding owned by one frame that sits on top of
--   the player's normal bindings. Clearing that frame's overrides gives the keys back.
-- * We bind D-pad left/right to "click our hidden Previous/Next button". Their
--   OnClick changes the channel.
-- * Combat lockdown: in combat the game blocks addons from changing bindings. So the
--   owner is a secure handler frame: code written as strings in its attributes
--   ("snippets") runs in Blizzard's restricted sandbox, which may change bindings even
--   in combat. A state driver (RegisterStateDriver) flips its 'state-combat' attribute
--   when combat starts, and the '_onstate-combat' snippet clears the bindings, so the
--   D-pad goes back to normal.
-- * Taint: values an addon writes into Blizzard's Lua tables are marked as
--   addon-owned, and Blizzard code that later reads them during protected work gets
--   blocked. We change the channel only through the edit box's own SetChatType/
--   UpdateHeader, the same calls Blizzard's Tab-to-cycle-whispers uses, so nothing of
--   ours is stored in Blizzard tables.

-- owner: secure frame that carries the D-pad override bindings (created the first
-- time a chat box is focused).
local owner
-- True while the D-pad bindings are currently installed.
local active = false
-- Seconds between polls, and the time accumulated toward the next one.
local pollInterval = .03
local elapsed = 0
-- Each D-pad key ("PADDLEFT"/"PADDRIGHT") and the binding we put on it; used to notice
-- if another addon has taken a key.
local bindings = {
 [GAMEPAD_DPAD_LEFT] = 'CLICK GamepadChatCyclePrevious:LeftButton',
 [GAMEPAD_DPAD_RIGHT] = 'CLICK GamepadChatCycleNext:LeftButton',
}
-- channelLegend: our own "Switch Channel" prompt. attachedLegend: the chat footer's
-- legend it is currently anchored next to, or nil.
local channelLegend, attachedLegend

--- True in combat lockdown (addons can't change bindings) or while Blizzard's combat
--- addon restriction is on. We do nothing then.
local function Restricted()
 return InCombatLockdown() or C_RestrictedActions.IsAddOnRestrictionActive(Enum.AddOnRestrictionType.Combat)
end

--- The focused chat edit box and its chat frame, or nothing. A forbidden frame is part
--- of Blizzard's sealed UI (the store, some secure dialogs): addon code can't read or
--- call anything on it, so we check that first.
local function ChatFocus()
 local box = GetCurrentKeyBoardFocus()
 if not box or box:IsForbidden() then return end
 local frame = box.chatFrame
 if frame and frame.editBox == box and frame:IsShown() then return box, frame end
end

--- Shows our "Switch Channel" hint next to the chat frame's footer legend, or hides it
--- when `frame` is nil. The hint is our own frame built from Blizzard's prompt art; the
--- footer is only used as an anchor, so its internals stay untouched.
local function UpdateLegend(frame)
 local footer = frame and frame.footer
 local legend = footer and footer.inputLegend
 if not legend or not legend:IsVisible() then
  if attachedLegend then channelLegend:Hide(); attachedLegend = nil end
  return
 end
 if not channelLegend then
  -- CreateInputLegend stores the legend on its parent under the given key. Parenting
  -- to our own host frame keeps that write off UIParent, so we never add fields to a
  -- Blizzard frame.
  local host = CreateFrame('Frame', nil, UIParent)
  channelLegend = InputPromptLegends.CreateInputLegend(host, 'channelLegend')
  local prompt = channelLegend:GetOrCreatePromptFrameUsingTemplateAndInputs('StandardOneIcon', {GAMEPAD_DPAD_HORIZONTAL})
  prompt:SetPromptText('Switch Channel')
  prompt:EnablePrompt()
  prompt:Show()
  channelLegend:ApplyDefaultPromptPositioning()
 end
 if attachedLegend ~= legend then
  channelLegend:ClearAllPoints()
  channelLegend:SetPoint('TOPLEFT', legend, 'TOPRIGHT', 4, 0)
  channelLegend:Show()
  attachedLegend = legend
 end
end

--- The ordered list of channels the D-pad cycles through: Say, Yell, then Guild /
--- Party / Raid / Instance if they apply, then joined, enabled numbered channels by id.
--- Party and Raid mean your own group only (LE_PARTY_CATEGORY_HOME): in a group made
--- by the dungeon/raid finder, Blizzard turns them into Instance chat anyway
--- (ChatFrameEditBox UpdateHeader), which would make cycling backwards get stuck.
---@return table[] list  entries are {kind = 'SAY'|...|'CHANNEL', id = number|nil}
local function Available()
 local list = {{kind = 'SAY'}, {kind = 'YELL'}}
 if IsInGuild() then list[#list + 1] = {kind = 'GUILD'} end
 if IsInGroup(LE_PARTY_CATEGORY_HOME) then list[#list + 1] = {kind = 'PARTY'} end
 if IsInRaid(LE_PARTY_CATEGORY_HOME) then list[#list + 1] = {kind = 'RAID'} end
 if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then list[#list + 1] = {kind = 'INSTANCE_CHAT'} end
 local numbered = {}
 -- GetChannelList returns id, name, disabled for each joined channel, all in one list.
 local channels = {GetChannelList()}
 for i = 1, #channels, 3 do
  local id, disabled = channels[i], channels[i + 2]
  if type(id) == 'number' and id > 0 and not disabled then
   numbered[#numbered + 1] = {kind = 'CHANNEL', id = id}
  end
 end
 table.sort(numbered, function(a, b) return a.id < b.id end)
 for _, entry in ipairs(numbered) do list[#list + 1] = entry end
 return list
end

--- Moves the chat box to the next (+1) or previous (-1) channel, wrapping around. If
--- the current channel is not in the list, it starts from one end. Only changes the
--- channel header; it never touches the draft text, caret or focus, and sends nothing.
---@param direction number  1 or -1
local function Cycle(direction)
 if Restricted() or not InputUtil.IsGamepadUIEnabled() then return end
 local box = ChatFocus()
 if not box then return end
 local kind, id = box:GetChatType(), box:GetChannelTarget()
 local list = Available()
 local index
 for i, entry in ipairs(list) do
  if entry.kind == kind and (kind ~= 'CHANNEL' or entry.id == id) then index = i; break end
 end
 index = index or (direction > 0 and 0 or 1)
 local entry = list[(index - 1 + direction) % #list + 1]
 box:SetChatType(entry.kind)
 box:SetChannelTarget(entry.id)
 box:UpdateHeader()
end

--- Builds the secure owner and the two hidden Previous/Next click buttons.
local function Create()
 owner = CreateFrame('Frame', 'GamepadChatCycleOwner', UIParent, 'SecureHandlerStateTemplate')
 owner:SetAttribute('cycle-left', GAMEPAD_DPAD_LEFT)
 owner:SetAttribute('cycle-right', GAMEPAD_DPAD_RIGHT)
 owner:SetAttribute('cycle-enabled', false)
 -- Snippet "refresh", run in the restricted sandbox: clears the owner's bindings,
 -- then binds the D-pad to the hidden buttons when enabled and not in combat.
 owner:SetAttribute('refresh', [[
  self:ClearBindings()
  if self:GetAttribute('cycle-enabled') and self:GetAttribute('state-combat') ~= 'combat' then
   self:SetBindingClick(true, self:GetAttribute('cycle-left'), 'GamepadChatCyclePrevious', 'LeftButton')
   self:SetBindingClick(true, self:GetAttribute('cycle-right'), 'GamepadChatCycleNext', 'LeftButton')
  end
 ]])
 owner:SetAttribute('_onstate-combat', [[if newstate == 'combat' then self:ClearBindings() end]])
 RegisterStateDriver(owner, 'combat', '[combat] combat; peaceful')
 for _, entry in ipairs({{'Previous', -1}, {'Next', 1}}) do
  local direction = entry[2]
  local button = CreateFrame('Button', 'GamepadChatCycle' .. entry[1], UIParent, 'SecureHandlerBaseTemplate')
  -- Invisible 1x1 and off screen, so it is never seen or clicked with the mouse.
  button:SetSize(1, 1)
  button:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', -100, -100)
  button:RegisterForClicks('AnyUp')
  button:SetScript('OnClick', function() Cycle(direction) end)
 end
end

--- Re-evaluates whether the bindings should be live: exactly while a chat box is
--- focused in the Gamepad UI, outside combat. Installs or removes them when that
--- changes (or when another addon took a key) and syncs the hint.
local function Update()
 -- In combat the state driver has already dropped the bindings; just hide the hint.
 if Restricted() then UpdateLegend(); return end
 local box, frame = ChatFocus()
 if not box and not active then return end
 local enabled = box ~= nil and InputUtil.IsGamepadUIEnabled()
 if not owner then
  if not enabled then return end
  Create()
 end
 local lost = false
 if enabled then
  for key, action in pairs(bindings) do
   if GetBindingAction(key, true) ~= action then lost = true; break end
  end
 end
 if enabled ~= active or lost then
  owner:SetAttribute('cycle-enabled', enabled)
  owner:Execute("self:RunAttribute('refresh')")
  active = enabled
 end
 UpdateLegend(enabled and frame or nil)
end

-- Polled every ~30 ms rather than driven by events, so we also notice another addon
-- taking over the D-pad and the interface style changing; the chat focus events alone
-- wouldn't cover those. (WoW only runs OnUpdate scripts on frames, hence the frame.)
local poll = CreateFrame('Frame')
poll:SetScript('OnUpdate', function(_, dt)
 elapsed = elapsed + dt
 if elapsed < pollInterval then return end
 elapsed = 0
 Update()
end)
