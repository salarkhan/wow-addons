-- Gamepad Aura Tooltips
--
-- In the Gamepad UI the game pops up a buff or debuff's tooltip next to its icon
-- for a few seconds when you get it. It also does this every time an aura gains
-- or loses a stack or is refreshed, so an aura like the Tauren racial
-- Plainsrunning (a new stack every few seconds while running) keeps popping up.
-- This addon shows the tooltip for new auras only (unless you turn stack changes
-- back on), and never for auras on a block list.
--
-- Background for readers new to WoW addons:
--
-- * Blizzard's version lives in BuffFrameMixin:Update in
--   Blizzard_BuffFrame/BuffFrame.lua (client build 1.60.1, which is what these
--   references were checked against). It runs on every UNIT_AURA event, which
--   lists the auras that were added, updated (any change, including stacks and
--   refreshes) and removed, and queues a tooltip for every added AND updated one.
--
-- * "Taint": Blizzard's own UI code is trusted. Anything an addon touches
--   (a function it replaces, a table value it writes) becomes "tainted", and
--   trusted code that reads it becomes untrusted too. Untrusted code is blocked
--   from protected actions, like cancelling a buff with a right-click. So we can't
--   just edit Blizzard's tooltip queue: that would taint the buff frame.
--
-- * A "CVar" is a saved game setting (the kind you can change with /console).
--   Blizzard's version only runs while the CVar GamepadShowAutoAuraTooltip is on.
--   This addon keeps it off and runs its own copy of the same tooltip queue.
--
-- * Even changing that CVar during play would taint the buff frame: Blizzard keeps
--   a copy of the value (CVarCallbackRegistry in Blizzard_SharedXMLBase/CvarUtil.lua)
--   that gets filled in by code running on the addon's behalf. So the addon only
--   writes the CVar on logout or /reload, when the UI is shutting down. The next
--   session starts with it already off. The first session after installing, it is
--   still on, so the addon stays out of the way and asks for a /reload.

local cvar = 'GamepadShowAutoAuraTooltip'

-- Blizzard's numbers, from the top of BuffFrame.lua.
local displaySeconds = BUFF_TOOLTIP_DISPLAY_TIME
local queueSize = BUFF_TOOLTIP_QUEUE_SIZE

-- The block list starts with these. Entries are spell IDs (numbers) or lower-case
-- spell names (strings). A name only matches on a client in that language.
local defaultBlocked = { ['plainsrunning'] = true }

-- Saved settings (GamepadAuraTooltipsDB, see the .toc). WoW loads saved variables
-- just before PLAYER_LOGIN, so this is nil until then.
local db
-- True when this session's tooltips are ours: the CVar was off at login.
local cvarWasOff = false

-- Aura IDs waiting for a tooltip. The first one is the one on screen.
local queue = {}
local showTimer, hideTimer

-- Our own tooltip, built from the same template as Blizzard's BuffFrameTooltip.
local tooltip = CreateFrame('GameTooltip', 'GamepadAuraTooltipsTooltip', UIParent, 'GameTooltipTemplate')
-- Like BuffFrameTooltip: keeps the "time left" line counting down.
tooltip:SetScript('OnUpdate', GameTooltip_OnUpdate)

local function Print(text) print('|cff88ccffGamepad Aura Tooltips:|r ' .. text) end

local function Active() return db.enabled and cvarWasOff end

--- The unit the buff frame shows: the player, or the vehicle they are in.
local function Unit() return PlayerFrame.unit end

--- True if `frame` is one of the player aura frames, or inside one.
--- ExternalDefensivesFrame only exists on some game types, so it may be nil.
local function IsAuraFrame(frame)
 while frame do
  if frame == BuffFrame or frame == DebuffFrame or frame == ExternalDefensivesFrame then return true end
  frame = frame:GetParent()
 end
 return false
end

--- Same rule as Blizzard's BuffFrameMixin:ShouldProcessTooltipQueue: only in the
--- Gamepad UI, and not while you are browsing your auras (gamepad focus on the
--- aura frames, or the cursor on an aura icon).
local function ShouldProcess()
 if not InputUtil.IsGamepadUIEnabled() then return false end
 if IsAuraFrame(SmartNavigation:GetActiveFrame()) then return false end
 for _, frame in ipairs(GetMouseFoci()) do
  -- Forbidden frames (some nameplates) can't be read by addon code at all.
  if not frame:IsForbidden() and frame.auraType and IsAuraFrame(frame) then return false end
 end
 return true
end

--- True if addon code may use `value`. The game can make aura data "secret":
--- every aura in restricted content (C_Secrets.ShouldAurasBeSecret), and some
--- auras anywhere (C_Secrets.ShouldUnitAuraInstanceBeSecret). A UNIT_AURA that
--- carries one has secret fields (isFullUpdate, addedAuras, ...), and an aura
--- icon showing one has a secret buttonInfo.auraInstanceID. Testing, comparing or
--- looping over a secret value from addon code errors, so check first.
--- issecretvalue and type are safe on any value, nil included (Blizzard's /dump,
--- Blizzard_SharedXML/Dump.lua, calls both on anything while forced insecure).
--- A table can be plain itself but flagged so that reading it gives secrets;
--- canaccesstable catches that.
local function Readable(value)
 if issecretvalue(value) then return false end
 return type(value) ~= 'table' or canaccesstable(value)
end

--- True if every AuraData field this addon reads is readable.
local function ReadableAura(aura)
 return Readable(aura) and Readable(aura.auraInstanceID) and Readable(aura.spellId)
  and Readable(aura.name) and Readable(aura.isHarmful)
end

--- True if the aura (an AuraData table that passed ReadableAura) is on the block
--- list.
local function Blocked(aura)
 return db.blocked[aura.spellId] or db.blocked[aura.name:lower()] or false
end

--- The aura icon currently showing this aura, or nil.
local function FindButton(auraInstanceID)
 for _, frame in ipairs({ BuffFrame, DebuffFrame, ExternalDefensivesFrame }) do
  for _, button in ipairs(frame.auraFrames) do
   -- hasValidInfo is a plain true/false Blizzard sets, and buttonInfo a plain
   -- table it builds, but the ID inside is secret for a secret aura (never ours).
   local id = button.hasValidInfo and Readable(button.buttonInfo) and button.buttonInfo.auraInstanceID
   if Readable(id) and id == auraInstanceID then
    return button
   end
  end
 end
end

local function CancelTimers()
 if showTimer then showTimer:Cancel(); showTimer = nil end
 if hideTimer then hideTimer:Cancel(); hideTimer = nil end
end

--- Drops an aura from the queue, hiding its tooltip if it is the one on screen.
local function Remove(auraInstanceID)
 if queue[1] == auraInstanceID then
  tooltip:Hide()
  CancelTimers()
 end
 tDeleteItem(queue, auraInstanceID)
end

local function Clear()
 wipe(queue)
 tooltip:Hide()
 CancelTimers()
end

--- Queues an aura. `urgent` (a new debuff) replaces whatever is on screen.
local function Add(auraInstanceID, urgent)
 if not ShouldProcess() then return end
 if tContains(queue, auraInstanceID) or #queue >= queueSize then return end
 if urgent then
  Remove(queue[1])
  table.insert(queue, 1, auraInstanceID)
 else
  table.insert(queue, auraInstanceID)
 end
end

--- Shows the tooltip for the first aura in the queue, unless one is already up.
--- After `displaySeconds` it hides it and moves on to the next.
local function ShowNext()
 local auraInstanceID = queue[1]
 if auraInstanceID == nil or showTimer or hideTimer then return end
 -- A 0-second timer runs on the next screen refresh. Blizzard waits the same way,
 -- so the aura icons have caught up with this UNIT_AURA before we look for one.
 showTimer = C_Timer.NewTimer(0, function()
  showTimer = nil
  local button = ShouldProcess() and FindButton(auraInstanceID)
  if not button then
   -- No icon to point at (or you started browsing your auras): skip it.
   Remove(auraInstanceID)
   ShowNext()
   return
  end
  tooltip:SetOwner(button, 'ANCHOR_BOTTOMLEFT')
  tooltip:SetFrameLevel(button:GetFrameLevel() + 2)
  tooltip:SetUnitAuraByAuraInstanceID(Unit(), auraInstanceID)
  hideTimer = C_Timer.NewTimer(displaySeconds, function()
   hideTimer = nil
   Remove(auraInstanceID)
   ShowNext()
  end)
 end)
end

--- UNIT_AURA handler. `info` lists what changed: addedAuras (full AuraData
--- tables), updatedAuraInstanceIDs and removedAuraInstanceIDs. Updates (stack
--- changes, refreshes) are skipped unless `/auratips stacks on`; that is the
--- whole point of the addon. isFullUpdate means
--- "everything was reloaded" (login, zoning), not "you just got these auras", so
--- like Blizzard we show nothing for it.
local function OnUnitAura(unit, info)
 if not Active() or unit ~= Unit() then return end
 -- Secret aura data (see Readable) is skipped: no tooltip for it. Check before
 -- reading anything, isFullUpdate included.
 if C_Secrets.ShouldAurasBeSecret() or not Readable(info) or not Readable(info.isFullUpdate)
  or info.isFullUpdate then
  return
 end
 local added, updated, removed = info.addedAuras, info.updatedAuraInstanceIDs, info.removedAuraInstanceIDs
 if Readable(added) then
  for _, aura in ipairs(added or {}) do
   if ReadableAura(aura) and not Blocked(aura) then Add(aura.auraInstanceID, aura.isHarmful) end
  end
 end
 if db.stacks and Readable(updated) then
  for _, auraInstanceID in ipairs(updated or {}) do
   -- Updates only carry the ID, so look the aura up for the block list check.
   local aura = Readable(auraInstanceID) and C_UnitAuras.GetAuraDataByAuraInstanceID(unit, auraInstanceID)
   if aura and ReadableAura(aura) and not Blocked(aura) then Add(auraInstanceID) end
  end
 end
 -- If the removals are secret, a queued aura that went away is still dropped:
 -- ShowNext finds no icon for it, or its hide timer runs out.
 if Readable(removed) then
  for _, auraInstanceID in ipairs(removed or {}) do
   if Readable(auraInstanceID) then Remove(auraInstanceID) end
  end
 end
 ShowNext()
end

local function InitDB()
 GamepadAuraTooltipsDB = GamepadAuraTooltipsDB or {}
 db = GamepadAuraTooltipsDB
 if db.blocked == nil then
  db.blocked = CopyTable(defaultBlocked)
 end
 if db.enabled == nil then db.enabled = true end
 -- The CVar value to give back when the addon is turned off. Any value other
 -- than '0' is the player's (this addon only ever writes '0' or this value back).
 local current = GetCVar(cvar)
 if current ~= '0' or db.original == nil then db.original = current end
 cvarWasOff = current == '0'
 if db.enabled and not cvarWasOff then
  Print('Type /reload once to finish turning on (the game\'s own version is still on this session).')
 end
end

-- Addons get game events through a frame: register the events, then handle
-- them in its OnEvent script.
local events = CreateFrame('Frame')
events:RegisterEvent('PLAYER_LOGIN')
events:RegisterEvent('PLAYER_LOGOUT')
events:RegisterEvent('INPUT_DEVICE_INTERFACE_TRANSITION')
events:SetScript('OnEvent', function(_, event, ...)
 if event == 'UNIT_AURA' then
  OnUnitAura(...)
 elseif event == 'PLAYER_LOGIN' then
  InitDB()
  events:RegisterUnitEvent('UNIT_AURA', 'player', 'vehicle')
  -- Blizzard empties its queue when you mouse over an aura icon or move gamepad
  -- focus onto the buffs. hooksecurefunc runs Clear right after Blizzard's
  -- function without replacing it, so Blizzard's code stays untainted.
  hooksecurefunc(BuffFrame, 'ClearAuraTooltipQueue', Clear)
 elseif event == 'PLAYER_LOGOUT' then
  -- Also fires on /reload. The UI is shutting down, so the write can't taint
  -- anything. Off while the addon is on; the player's own value otherwise.
  SetCVar(cvar, db.enabled and '0' or db.original)
 elseif event == 'INPUT_DEVICE_INTERFACE_TRANSITION' then
  -- Switched between gamepad and mouse/keyboard.
  Clear()
 end
end)

--- Parses a block list entry: a spell ID, a shift-clicked spell link, or a name.
local function ParseSpell(text)
 local id = tonumber(text) or tonumber(text:match('|Hspell:(%d+)'))
 if id then return id end
 if text ~= '' then return text:lower() end
end

local function Describe(key)
 if type(key) == 'number' then
  local name = C_Spell.GetSpellName(key)
  return name and ('%s (%d)'):format(name, key) or tostring(key)
 end
 return '"' .. key .. '" (by name)'
end

local usage = {
 '/auratips on|off            this addon\'s tooltips (off gives the game\'s own version back after /reload)',
 '/auratips stacks on|off     also show them when an aura gains/loses a stack or is refreshed',
 '/auratips block <id|name>   never show this aura (a shift-clicked spell link works too)',
 '/auratips unblock <id|name>',
 '/auratips auras             your current auras with their spell IDs',
 '/auratips status',
}

-- Slash commands: WoW looks for SLASH_<KEY>1, SLASH_<KEY>2, ... globals and calls
-- SlashCmdList.<KEY> with the rest of the line. The two <KEY>s must match.
SLASH_GAMEPADAURATOOLTIPS1 = '/auratips'
SlashCmdList.GAMEPADAURATOOLTIPS = function(message)
 if not db then Print('Not ready yet.') return end
 local command, argument = message:match('^%s*(%S*)%s*(.-)%s*$')
 command = command:lower()
 if command == 'on' or command == 'off' then
  db.enabled = command == 'on'
  if not db.enabled then Clear() end
  Print('Aura tooltips: ' .. command .. (db.enabled == cvarWasOff and '' or ' (finishes after /reload)'))
 elseif command == 'stacks' then
  local mode = argument:lower()
  if mode == 'on' or mode == 'off' then db.stacks = mode == 'on' end
  Print('Tooltips on stack changes and refreshes: ' .. (db.stacks and 'on' or 'off'))
 elseif command == 'block' or command == 'unblock' then
  local key = ParseSpell(argument)
  if not key then Print('Give a spell ID or name.') return end
  db.blocked[key] = command == 'block' or nil
  Print((command == 'block' and 'Blocked ' or 'Unblocked ') .. Describe(key))
 elseif command == 'auras' then
  if C_Secrets.ShouldAurasBeSecret() then Print('The game is hiding aura details right now.') return end
  for _, filter in ipairs({ 'HELPFUL', 'HARMFUL' }) do
   AuraUtil.ForEachAura(Unit(), filter, nil, function(aura)
    if ReadableAura(aura) then
     Print(('%s (%d)%s'):format(aura.name, aura.spellId, Blocked(aura) and ' - blocked' or ''))
    else
     Print('(an aura the game hides from addons)')
    end
   end, true)
  end
 elseif command == 'status' then
  Print('Aura tooltips: ' .. (Active() and 'on' or 'off') .. (db.enabled == cvarWasOff and '' or ' (changes after /reload)'))
  Print('Tooltips on stack changes and refreshes: ' .. (db.stacks and 'on' or 'off'))
  local keys = {}
  for key in pairs(db.blocked) do keys[#keys + 1] = Describe(key) end
  table.sort(keys)
  Print('Blocked: ' .. (#keys > 0 and table.concat(keys, ', ') or 'none'))
 else
  for _, line in ipairs(usage) do Print(line) end
 end
end
