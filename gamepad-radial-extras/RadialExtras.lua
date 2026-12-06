-- Gamepad Radial Extras: two more wheels on the Gamepad UI's main menu radial.
--
-- * D-pad right: "Quick Say", eight canned chat lines.
-- * D-pad down: "Emotes", animated emotes over several pages; the east segment
--   ("More") flips to the next page. It replaces Blizzard's "Toggle Sit" there, and
--   Sit moves onto the Emotes wheel.
--
-- How it plugs into Blizzard's radial (Blizzard_Gamepad/UI/Radials/GamepadRadial.lua):
-- * The row of D-pad hints under the wheel is GamepadRadial.ContextActionSelector.
--   Its defaultOptions table maps a D-pad key to a handler; Blizzard only fills up
--   (Target Emotes) and down (Toggle Sit). We take right, and replace down.
-- * Blizzard's Target Emotes option opens a "custom page": a table
--   { header = ..., buttons = { up to 8 segment handlers } } passed to
--   GamepadRadial:ActivateRadial. We build our wheels the same way, so they get the
--   native look, stick input and sounds, and B returns to the main menu.
-- * Blizzard's handler classes are file-local, so we reach them through the
--   metatables of handlers it already made (segmentOptions.bags, and the Target
--   Emotes option). Our handlers then run Blizzard's own methods; only the data
--   (labels, icons, actions) is ours.
-- * Quick Say sends through GamepadRadial:SendRadialChat, a Blizzard helper that
--   nothing in the stock UI calls: it closes the radial, replaces %s with the
--   target's name and picks the channel (instance, raid, party, otherwise say).
--
-- Taint: our handlers live in Blizzard's tables, so Blizzard's radial code reads
-- addon values. Whether that gets a Blizzard panel opened from the radial blocked in
-- combat has to be checked in game (see README).

-- Edit these to taste. Each wheel holds 8 lines, placed counter-clockwise starting
-- east. In `text`, %s becomes your target's name; write %% for a literal percent.
local quickSay = {
 {label = 'Hello', text = 'Hello!'},
 {label = 'Thanks', text = 'Thanks!'},
 {label = 'Good Game', text = 'gg, thanks for the group!'},
 {label = 'One Sec', text = 'One sec'},
 {label = 'Ready', text = 'Ready!'},
 {label = 'Out of Mana', text = 'Out of mana'},
 {label = 'Sorry', text = 'Sorry!'},
 {label = 'On My Way', text = 'On my way'},
}

-- Emote tokens (C_ChatInfo.PerformEmote) with labels: Blizzard's animated EmoteList
-- (ChatEmoteConstants.lua) minus the ones already on its Target Emotes wheel, plus a
-- few greetings and answers. Seven per page. An entry may give `action` instead of
-- `token`: Sit uses ToggleSit, the same call as the D-pad down option it replaces
-- (it also stands you back up).
local emotes = {
 {label = 'Sit', action = function() ToggleSit() end},
 {label = 'Bow', token = 'BOW'},
 {label = 'Applaud', token = 'APPLAUD'},
 {label = 'Laugh', token = 'LAUGH'},
 {label = 'Salute', token = 'SALUTE'},
 {label = 'Flex', token = 'FLEX'},
 {label = 'Roar', token = 'ROAR'},
 {label = 'Cry', token = 'CRY'},
 {label = 'Beg', token = 'BEG'},
 {label = 'Eat', token = 'EAT'},
 {label = 'Kiss', token = 'KISS'},
 {label = 'Rude', token = 'RUDE'},
 {label = 'Shy', token = 'SHY'},
 {label = 'Talk', token = 'TALK'},
 {label = 'Lean', token = 'LEAN'},
 {label = 'Sleep', token = 'SLEEP'},
 {label = 'Nod', token = 'NOD'},
 {label = 'No', token = 'NO'},
 {label = 'Thank', token = 'THANK'},
 {label = 'Bye', token = 'BYE'},
 {label = 'Congrats', token = 'CONGRATULATE'},
}

local SEGMENTS = 8
-- Emote pages keep the east segment (index 1) for "More".
local EMOTES_PER_PAGE = SEGMENTS - 1
-- Icons Blizzard's own radial uses: the chat atlas and the emote file id.
local CHAT_ICON = 'gamepad-radial-icon-chat'
local EMOTE_ICON = 3750314

--- Prints a one-line notice in the chat frame.
local function Notice(message)
 print('|cffffd200Radial Extras:|r ' .. message)
end

--- Builds the Quick Say page.
---@param radial table  GamepadRadial
---@param Segment table  Blizzard's BasicSegmentHandler class
local function QuickSayPage(radial, Segment)
 local buttons = {}
 for index = 1, math.min(#quickSay, SEGMENTS) do
  local entry = quickSay[index]
  buttons[index] = Segment.Create({
   label = entry.label,
   icon = CHAT_ICON,
   action = function() radial:SendRadialChat(entry.text) end,
  })
 end
 return {header = 'Quick Say', buttons = buttons}
end

--- Builds the Emotes pages, each with a "More" segment that flips to the next one
--- (wrapping); a single page gets no "More".
---@param radial table  GamepadRadial
---@param Segment table  Blizzard's BasicSegmentHandler class
local function EmotePages(radial, Segment)
 local count = math.ceil(#emotes / EMOTES_PER_PAGE)
 local pages = {}
 for p = 1, count do
  pages[p] = {header = count > 1 and ('Emotes (%d/%d)'):format(p, count) or 'Emotes', buttons = {}}
 end
 for i, entry in ipairs(emotes) do
  local p = math.ceil(i / EMOTES_PER_PAGE)
  local slot = (i - 1) % EMOTES_PER_PAGE + 2
  pages[p].buttons[slot] = Segment.Create({
   label = entry.label,
   icon = EMOTE_ICON,
   action = entry.action or function() C_ChatInfo.PerformEmote(entry.token) end,
  })
 end
 if count > 1 then
  for p = 1, count do
   local nextPage = pages[p % count + 1]
   pages[p].buttons[1] = Segment.Create({
    label = ('More (%d/%d)'):format(p % count + 1, count),
    icon = EMOTE_ICON,
    -- Returning false keeps the radial open (BasicSegmentHandler:Trigger).
    action = function()
     radial:ActivateRadial(nextPage)
     PlaySound(SOUNDKIT.GAMEPAD_RADIAL_MENU_TAB_OVER)
     return false
    end,
   })
  end
 end
 return pages
end

--- Puts Quick Say on D-pad right and Emotes on D-pad down of the radial's context row.
local function Install()
 local radial = GamepadRadial
 local selector = radial and radial.ContextActionSelector
 local options = selector and selector.defaultOptions
 local bags = radial and radial.segmentOptions and radial.segmentOptions.bags
 local targetEmotes = options and options[GAMEPAD_DPAD_TOP]
 local bagsClass = bags and getmetatable(bags)
 local optionClass = targetEmotes and getmetatable(targetEmotes)
 if not (bagsClass and optionClass and selector.indicators and radial.SendRadialChat) then
  Notice("the Gamepad radial isn't laid out as expected (client update?); not loaded.")
  return
 end
 local Segment, ContextOption = bagsClass.__index, optionClass.__index

 local quickSayPage = QuickSayPage(radial, Segment)
 local emotePages = EmotePages(radial, Segment)
 local wheels = {
  [GAMEPAD_DPAD_RIGHT] = {label = 'Quick Say', pages = {quickSayPage}},
  -- `replaces`: the label of the Blizzard option we expect there and may take over.
  [GAMEPAD_DPAD_BOTTOM] = {label = 'Emotes', pages = emotePages, replaces = RADIAL_LABEL_TOGGLE_SIT},
 }

 for key, wheel in pairs(wheels) do
  local current = options[key]
  if current and not (wheel.replaces and current.label == wheel.replaces) then
   Notice(('D-pad %s already holds something unexpected on the radial; skipped %s.'):format(key, wheel.label))
  else
   local handler = ContextOption.Create({
    label = wheel.label,
    -- Opens the wheel's first page unless one of its pages is already showing.
    action = function()
     if tIndexOf(wheel.pages, radial.currentPage) then return end
     radial:ActivateRadial(wheel.pages[1])
     PlaySound(SOUNDKIT.GAMEPAD_RADIAL_MENU_EMOTES_OPEN)
    end,
   })
   -- Init already attached the defaults; if they are what's shown, swap ours onto the
   -- indicator. Later SetMenuOptions calls (the group finder swaps the row) re-attach it.
   local shown = selector.options == options
   if current and shown then current:Detach() end
   options[key] = handler
   if shown then handler:Attach(selector.indicators[key]) end
  end
 end
end

local loader = CreateFrame('Frame')
loader:RegisterEvent('PLAYER_LOGIN')
loader:SetScript('OnEvent', function(self)
 self:UnregisterAllEvents()
 Install()
end)
