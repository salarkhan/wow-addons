-- Gamepad Chat Cycle: D-pad left/right cycles the chat channel while the chat
-- box has focus.

-- owner: secure frame that carries the D-pad override bindings (created lazily).
local owner
-- Anchor for the invisible 1x1 secure buttons: off-screen so they are never seen or clicked.
local offscreen = -100
-- True while the D-pad bindings are currently installed.
local active = false
-- keys: binding names for 'left'/'right'. pollInterval: seconds between polls. elapsed: time accumulated toward the next one.
local keys = {}
local pollInterval = .03
local elapsed = 0
-- Used to confirm that each key still triggers our click button (same index order in both lists).
local bindingKeys = {'left', 'right'}
local bindingActions = {'CLICK GamepadChatCyclePrevious:LeftButton', 'CLICK GamepadChatCycleNext:LeftButton'}
-- channelLegend: our own "Switch Channel" prompt frame. attachedFooter: the native
-- footer legend it is currently anchored to, or nil.
local channelLegend, attachedFooter

--- True if `v` is a secret value (hidden from addons in combat; comparing it errors).
local function Secret(v) return issecretvalue and issecretvalue(v) or false end
--- True only for a real, positive, non-secret number. Used to validate channel ids.
local function PositiveNumber(v) return not Secret(v) and type(v) == 'number' and v > 0 end

--- True in combat, or when the combat add-on restriction is active or unreadable. We do nothing then.
local function Restricted()
 if InCombatLockdown() then return true end
 if C_RestrictedActions and C_RestrictedActions.IsAddOnRestrictionActive and Enum and Enum.AddOnRestrictionType then
  local value = C_RestrictedActions.IsAddOnRestrictionActive(Enum.AddOnRestrictionType.Combat)
  return Secret(value) or value
 end
 return false
end

--- True if `frame` is a forbidden (protected, untouchable) frame.
local function Forbidden(frame)
 return frame and frame.IsForbidden and frame:IsForbidden()
end

--- Returns box, frame if `box` is the edit box of the shown chat frame `frame` and it
--- has focus; otherwise nothing. All the cheap sanity checks live here so callers can
--- just ask "is a chat box focused?".
local function IsChat(frame, box)
 if not frame or not box or Forbidden(frame) or Forbidden(box) or not frame.IsShown or frame.editBox ~= box then return end
 local shown = frame:IsShown()
 if Secret(shown) or not shown then return end
 if not box.GetChatType or not box.SetChatType or not box.UpdateHeader then return end
 local focused
 if box.HasFocus then focused = box:HasFocus() elseif frame.HasGamepadFocus then focused = frame:HasGamepadFocus() end
 if not Secret(focused) and focused then return box, frame end
end

--- Finds the focused chat edit box, trying in order: the keyboard-focus widget, the
--- gamepad UI's focused frame, then the selected chat frame. Returns box, frame or nothing.
local function ChatFocus()
 local edit = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
 if Secret(edit) or Forbidden(edit) then return end
 if edit then return IsChat(edit.chatFrame, edit) end
 local manager = GamepadMode and GamepadMode.FrameControlsManager
 if manager and manager.isUIFocused == true then
  local frame = manager.focusedFrame
  if not Secret(frame) and not Forbidden(frame) then return IsChat(frame, frame and frame.editBox) end
  return
 end
 local frame = SELECTED_CHAT_FRAME
 return IsChat(frame, frame and frame.editBox)
end

--- True when the game is using the native Gamepad interface style (CVar InputDeviceInterfaceStyle == 1).
local function NativeStyle()
 local style = C_CVar and C_CVar.GetCVar('InputDeviceInterfaceStyle')
 return not Secret(style) and tonumber(style) == 1
end

--- Shows or hides our "Switch Channel" hint next to the native footer legend of
--- `frame`. Pass nil to hide it. Creates the hint lazily, reusing Blizzard's prompt
--- art on our own frame so the native footer's internals stay untouched.
local function UpdateLegend(frame)
 local footer = frame and frame.footer
 local legend = not Secret(footer) and footer and footer.inputLegend
 if Secret(legend) or Forbidden(legend) then legend = nil end
 local visible = legend and legend:IsVisible()
 if Secret(visible) or not visible then
  if attachedFooter then channelLegend:Hide(); attachedFooter = nil end
  return
 end
 if not channelLegend then
  if not GAMEPAD_DPAD_HORIZONTAL or not InputPromptLegends or not InputPromptLegends.CreateInputLegend then return end
  -- Reuse Blizzard's artwork on our own frame. The native footer is only an
  -- anchor, so its prompt cache and refresh path stay untouched.
  local host = CreateFrame('Frame', nil, UIParent)
  channelLegend = InputPromptLegends.CreateInputLegend(host, 'channelLegend')
  local prompt = channelLegend:GetOrCreatePromptFrameUsingTemplateAndInputs('StandardOneIcon', {GAMEPAD_DPAD_HORIZONTAL})
  prompt:SetPromptText('Switch Channel')
  prompt:EnablePrompt()
  prompt:Show()
  channelLegend:ApplyDefaultPromptPositioning()
 end
 if attachedFooter ~= legend then
  channelLegend:ClearAllPoints()
  channelLegend:SetPoint('TOPLEFT', legend, 'TOPRIGHT', 4, 0)
  channelLegend:Show()
  attachedFooter = legend
 end
end

--- The ordered list of channels D-pad can cycle through: Say, Yell, then Guild /
--- Party / Raid / Instance if they apply, then joined numbered channels by id.
---@return table[] list  entries are {kind = 'SAY'|...|'CHANNEL', id = number|nil}
local function Available()
 local list = {{kind = 'SAY'}, {kind = 'YELL'}}
 if IsInGuild and IsInGuild() then list[#list + 1] = {kind = 'GUILD'} end
 if IsInGroup and IsInGroup() then list[#list + 1] = {kind = 'PARTY'} end
 if IsInRaid and IsInRaid() then list[#list + 1] = {kind = 'RAID'} end
 if IsInGroup and LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then list[#list + 1] = {kind = 'INSTANCE_CHAT'} end
 local numbered = {}
 if GetChannelList then
  local channels = {GetChannelList()}
  for i = 1, #channels, 3 do
   local id, name, disabled = channels[i], channels[i + 1], channels[i + 2]
   if PositiveNumber(id) and not Secret(name) and type(name) == 'string' and not Secret(disabled) and not disabled then
    numbered[#numbered + 1] = {kind = 'CHANNEL', id = id}
   end
  end
 end
 table.sort(numbered, function(a, b) return a.id < b.id end)
 for _, entry in ipairs(numbered) do list[#list + 1] = entry end
 return list
end

--- Moves the chat box to the next (+1) or previous (-1) channel, wrapping around. If
--- the current channel is not in the list, it starts from one end. Only changes the
--- channel header; it never touches draft text, caret, focus or sends anything.
---@param direction number  1 or -1
local function Cycle(direction)
 if Restricted() then return end
 local box = ChatFocus()
 if not box or not NativeStyle() then return end
 local kind = box:GetChatType()
 local id = box.GetChannelTarget and box:GetChannelTarget()
 if Secret(kind) or Secret(id) then return end
 local list = Available()
 local index
 for i, entry in ipairs(list) do
  if entry.kind == kind and (kind ~= 'CHANNEL' or entry.id == id) then index = i; break end
 end
 index = index or (direction > 0 and 0 or 1)
 local entry = list[(index - 1 + direction) % #list + 1]
 box:SetChatType(entry.kind)
 if box.SetChannelTarget then box:SetChannelTarget(entry.id) end
 box:UpdateHeader()
 -- Do not replace text, move the caret, change focus, or send the draft.
end

--- Builds the secure owner and the two hidden Previous/Next click buttons (once, the
--- first time a chat box is focused). Returns false if the D-pad key names cannot be read.
local function Create()
 keys.left = GAMEPAD_DPAD_LEFT or 'PADDLEFT'
 keys.right = GAMEPAD_DPAD_RIGHT or 'PADDRIGHT'
 if Secret(keys.left) or Secret(keys.right) or type(keys.left) ~= 'string' or type(keys.right) ~= 'string' then return false end
 owner = CreateFrame('Frame', 'GamepadChatCycleOwner', UIParent, 'SecureHandlerStateTemplate')
 owner:SetAttribute('cycle-left', keys.left)
 owner:SetAttribute('cycle-right', keys.right)
 owner:SetAttribute('cycle-enabled', false)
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
  button:SetSize(1, 1)
  button:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', offscreen, offscreen)
  button:RegisterForClicks('AnyUp')
  button:SetScript('OnClick', function() Cycle(direction) end)
 end
 return true
end

--- Re-evaluates whether the bindings should be live: they should be installed exactly
--- while a chat box is focused under the native Gamepad UI, outside combat. Installs or
--- removes them when that changes (or when another addon stole a key) and syncs the hint.
local function Update()
 if InCombatLockdown() then UpdateLegend(); return end
 local box, frame = ChatFocus()
 if not box and not active then return end
 if Restricted() then UpdateLegend(); return end
 local enabled = box ~= nil and NativeStyle()
 if not owner then
  if not enabled or not Create() then return end
 end
 local lost = false
 if enabled and GetBindingAction then
  for i, name in ipairs(bindingKeys) do
   local binding = GetBindingAction(keys[name], true)
   if Secret(binding) or binding ~= bindingActions[i] then lost = true; break end
  end
 end
 if enabled ~= active or lost then
  owner:SetAttribute('cycle-enabled', enabled)
  owner:Execute("self:RunAttribute('refresh')")
  active = enabled
 end
 UpdateLegend(enabled and frame or nil)
end

-- ~30 ms poll that keeps Update() current; chat focus has no convenient event.
local poll = CreateFrame('Frame')
poll:SetScript('OnUpdate', function(_, dt)
 elapsed = elapsed + dt
 if elapsed < pollInterval then return end
 elapsed = 0
 Update()
end)
