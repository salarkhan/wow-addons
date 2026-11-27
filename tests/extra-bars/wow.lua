-- wow.lua: a small, deterministic stand-in for the parts of the WoW client that
-- gamepad-extra-bars touches.
--
-- It is NOT a faithful client. It exists for characterization testing: the
-- current addon and a refactored copy run against the same stubs, and their
-- recordings are compared. Where the real client's behaviour is unknown, the
-- stub picks one plausible behaviour and both versions see the same one.
--
-- What it models:
--   * frames, textures, font strings, scripts, events, OnUpdate, visibility
--   * combat lockdown: protected calls made from insecure code during lockdown
--     are recorded as BLOCKED and not performed
--   * secure handlers: restricted snippets run as real Lua against frame handles
--     (_onattributechanged, _onstate-*, _onclick, wrapped OnClick, RunAttribute)
--   * the secure state driver manager: state/attribute drivers, macro
--     conditions, value coercion ("1" -> 1) and its updatetime clock
--   * override bindings (insecure and restricted), base bindings, key dispatch
--     with emulated modifiers, secure action buttons (a fired action is "cast")
--   * the native gamepad action bar, GamepadMode, the binding manager,
--     SmartNavigation, Edit Mode, tooltips, cursor and action slots
--
-- Assumptions that are guesses about the real client (shared by both versions):
--   * in a wrapped OnClick pre-body, `control` is a handle to the header that
--     supports GetFrameRef / RunAttribute
--   * override binding precedence: sticky (test-only) > priority > most recent
--   * a modified key ("CTRL-PAD1") falls back to the plain key if unbound

local M = {}

-- HARNESS_HIDE_SNIPPETS=1 prints snippet attributes without their hash, so a
-- comparison shows only behaviour (used by mutation testing).
local hideSnippets = os.getenv('HARNESS_HIDE_SNIPPETS') == '1'

-- Button indices returned by C_GamePad.ButtonBindingToIndex (0-based).
local buttonIndex = {
 PAD1 = 0, PAD2 = 1, PAD3 = 2, PAD4 = 3,
 PADLSHOULDER = 4, PADRSHOULDER = 5, PADLTRIGGER = 6, PADRTRIGGER = 7,
 PADDUP = 8, PADDDOWN = 9, PADDLEFT = 10, PADDRIGHT = 11,
 PADPADDLE1 = 12, PADPADDLE2 = 13,
}
local buttonCount = 14

-- Emulated keyboard modifiers in canonical binding-prefix order.
local modifierCVars = {
 {'ALT', 'GamePadEmulateAlt'},
 {'CTRL', 'GamePadEmulateCtrl'},
 {'SHIFT', 'GamePadEmulateShift'},
}

-- Methods a restricted frame handle exposes to snippets.
local handleMethods = {
 'GetAttribute', 'SetAttribute', 'IsShown', 'IsVisible', 'Show', 'Hide',
 'SetBindingClick', 'ClearBindings', 'GetName',
}

local function Pack(...) return {n = select('#', ...), ...} end

local function Hash(text)
 local h = 5381
 for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
 return ('%08x'):format(h)
end

local function Number(v)
 if v == math.floor(v) then return ('%d'):format(v) end
 return (('%.3f'):format(v):gsub('0+$', ''))
end

local function Format(v)
 local t = type(v)
 if t == 'number' then return Number(v) end
 if t == 'string' then
  if #v > 48 or v:find('\n') then
   if hideSnippets then return '<snippet>' end
   return ('<snippet %d bytes #%s>'):format(#v, Hash(v))
  end
  return ('%q'):format(v)
 end
 if t == 'table' then
  if type(v.HarnessLabel) == 'function' then return v:HarnessLabel() end
  return '<table>'
 end
 return tostring(v)
end

local function SortedKeys(t)
 local keys = {}
 for k in pairs(t) do keys[#keys + 1] = k end
 table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
 return keys
end

-- pairs() over sorted keys (numbers before strings, then by value).
local function SortedPairs(t)
 local keys = {}
 for k in next, t do keys[#keys + 1] = k end
 table.sort(keys, function(a, b)
  local ta, tb = type(a), type(b)
  if ta ~= tb then return ta < tb end
  if ta == 'number' or ta == 'string' then return a < b end
  return tostring(a) < tostring(b)
 end)
 local i = 0
 return function()
  i = i + 1
  local k = keys[i]
  if k ~= nil then return k, t[k] end
 end, t, nil
end

local function Serialize(value, indent, out)
 indent = indent or ''
 for _, k in ipairs(SortedKeys(value)) do
  local v = value[k]
  if type(v) == 'table' and type(v.HarnessLabel) ~= 'function' then
   out[#out + 1] = indent .. tostring(k) .. ':'
   Serialize(v, indent .. '  ', out)
  else
   out[#out + 1] = indent .. tostring(k) .. ' = ' .. Format(v)
  end
 end
 return out
end

local function FormatPoints(points)
 local parts = {}
 for _, name in ipairs(SortedKeys(points)) do
  local p = points[name]
  local rel = p.rel and p.rel:HarnessLabel() or 'parent'
  parts[#parts + 1] = ('%s>%s:%s(%s,%s)'):format(name, rel, p.relPoint, Number(p.x), Number(p.y))
 end
 return table.concat(parts, ' ')
end

-------------------------------------------------------------------------------
-- Regions: textures, mask textures, font strings
-------------------------------------------------------------------------------

local Region = {}
Region.__index = Region

local function NewRegion(world, kind, parent, layer, template)
 local region = setmetatable({
  world = world, kind = kind, parent = parent, layer = layer, template = template,
  shown = true, alpha = 1, points = {}, masks = 0,
 }, Region)
 parent.regions[#parent.regions + 1] = region
 return region
end

function Region:HarnessLabel() return '<' .. self.kind .. '>' end
function Region:GetName() return nil end
function Region:GetParent() return self.parent end
function Region:IsForbidden() return false end
function Region:SetAtlas(atlas) self.atlas = atlas end
function Region:GetAtlas() return self.atlas end
function Region:SetTexture(texture) self.texture = texture end
function Region:GetTexture() return self.texture end
function Region:SetSize(w, h) self.width, self.height = w, h end
function Region:SetWidth(w) self.width = w end
function Region:SetHeight(h) self.height = h end
function Region:SetAlpha(a) self.alpha = a end
function Region:GetAlpha() return self.alpha end
function Region:Show() self.shown = true end
function Region:Hide() self.shown = false end
function Region:SetShown(v) self.shown = v and true or false end
function Region:IsShown() return self.shown end
function Region:IsVisible() return self.shown and self.parent:IsVisible() end
function Region:AddMaskTexture() self.masks = self.masks + 1 end
function Region:SetText(text) self.text = text end
function Region:GetText() return self.text end
function Region:SetMaxLines(n) self.maxLines = n end
function Region:ClearAllPoints() self.points = {} end
function Region:SetAllPoints(rel) self.points = {ALL = {rel = rel, relPoint = 'ALL', x = 0, y = 0}} end
function Region:SetPoint(point, a, b, c, d)
 local rel, relPoint, x, y
 if type(a) == 'table' then rel, relPoint, x, y = a, b or point, c or 0, d or 0
 else x, y = a or 0, b or 0 end
 self.points[point] = {rel = rel, relPoint = relPoint or point, x = x, y = y}
end

-------------------------------------------------------------------------------
-- Frames
-------------------------------------------------------------------------------

local Frame = {}
Frame.__index = Frame

function Frame:HarnessLabel() return self.name or self.anonLabel end
function Frame:GetName() return self.name end
function Frame:GetParent() return self.parent end
function Frame:IsForbidden() return false end
function Frame:IsProtected() return self.protected end

-- False (and records BLOCKED) when insecure code touches a protected frame in combat.
function Frame:Allowed(what)
 local world = self.world
 if world.lockdown and world.secureDepth == 0 and self.protected then
  world:Log('BLOCKED %s on %s', what, self:HarnessLabel())
  return false
 end
 return true
end

function Frame:IsShown() return self.shown end
function Frame:IsVisible()
 if not self.shown then return false end
 if self.parent then return self.parent:IsVisible() end
 return true
end

-- Fires OnShow/OnHide on a frame whose visibility just changed, then on its shown descendants.
local function PropagateVisibility(frame, script)
 frame:Fire(script)
 for _, child in ipairs(frame.children) do
  if child.shown then PropagateVisibility(child, script) end
 end
end

function Frame:Show()
 if self.shown or not self:Allowed('Show') then return end
 self.shown = true
 if self.name and not self.native then self.world:Log('show %s', self.name) end
 if self:IsVisible() then PropagateVisibility(self, 'OnShow') end
end

function Frame:Hide()
 if not self.shown or not self:Allowed('Hide') then return end
 local wasVisible = self:IsVisible()
 self.shown = false
 if self.name and not self.native then self.world:Log('hide %s', self.name) end
 if wasVisible then PropagateVisibility(self, 'OnHide') end
end

function Frame:SetShown(v) if v then self:Show() else self:Hide() end end

function Frame:SetSize(w, h) if self:Allowed('SetSize') then self.width, self.height = w, h end end
function Frame:SetWidth(w) if self:Allowed('SetWidth') then self.width = w end end
function Frame:SetHeight(h) if self:Allowed('SetHeight') then self.height = h end end
function Frame:GetWidth() return self.width end
function Frame:GetHeight() return self.height end
function Frame:SetAlpha(a) self.alpha = a end
function Frame:GetAlpha() return self.alpha end
function Frame:SetScale(s) if self:Allowed('SetScale') then self.scale = s end end
function Frame:GetScale() return self.scale end
function Frame:EnableMouse(v) if self:Allowed('EnableMouse') then self.mouse = v and true or false end end
function Frame:IsMouseEnabled() return self.mouse end
function Frame:SetMovable(v) self.movable = v and true or false end
function Frame:SetClampedToScreen(v) self.clamped = v and true or false end
function Frame:RegisterForDrag(...) self.drag = table.concat({...}, ',') end
function Frame:SetFrameLevel(level) self.level = level end
function Frame:GetFrameLevel() return self.level end
function Frame:StartMoving() if self.movable then self.moving = true end end
function Frame:StopMovingOrSizing() self.moving = false end

function Frame:RegisterForClicks(...)
 if not self:Allowed('RegisterForClicks') then return end
 self.clicks = {}
 for _, kind in ipairs({...}) do self.clicks[kind] = true end
end

function Frame:ClearAllPoints() if self:Allowed('ClearAllPoints') then self.points = {} end end
function Frame:SetAllPoints(rel)
 if self:Allowed('SetAllPoints') then self.points = {ALL = {rel = rel, relPoint = 'ALL', x = 0, y = 0}} end
end
function Frame:SetPoint(point, a, b, c, d)
 if not self:Allowed('SetPoint') then return end
 Region.SetPoint(self, point, a, b, c, d)
end

-- Only CENTER-on-UIParent:BOTTOMLEFT anchoring is supported, which is all the addon uses.
function Frame:GetCenter()
 local p = self.points.CENTER
 if p and p.rel == self.world.env.UIParent and p.relPoint == 'BOTTOMLEFT' then return p.x, p.y end
end

function Frame:CreateTexture(_, layer, template) return NewRegion(self.world, 'Texture', self, layer, template) end
function Frame:CreateMaskTexture() return NewRegion(self.world, 'MaskTexture', self) end
function Frame:CreateFontString(_, layer, template) return NewRegion(self.world, 'FontString', self, layer, template) end

function Frame:SetScript(script, fn) self.scripts[script] = fn end
function Frame:GetScript(script) return self.scripts[script] end
function Frame:HookScript(script, fn)
 self.hooks[script] = self.hooks[script] or {}
 table.insert(self.hooks[script], fn)
end

-- Runs a script handler and its hooks as insecure (addon) code.
function Frame:Fire(script, ...)
 local handler = self.scripts[script]
 if handler then self.world:CallInsecure(handler, self, ...) end
 for _, hook in ipairs(self.hooks[script] or {}) do self.world:CallInsecure(hook, self, ...) end
end

function Frame:RegisterEvent(event) self.events[event] = true end
function Frame:UnregisterEvent(event) self.events[event] = nil end
function Frame:UnregisterAllEvents() self.events = {} end
function Frame:IsEventRegistered(event) return self.events[event] == true end

function Frame:SetAttribute(name, value)
 if not self:Allowed('SetAttribute ' .. tostring(name)) then return end
 self.attributes[name] = value
 self.world:AttributeChanged(self, name, value)
end
function Frame:GetAttribute(name) return self.attributes[name] end

function Frame:SetFrameRef(label, frame)
 if self:Allowed('SetFrameRef ' .. label) then self.refs[label] = frame end
end

function Frame:Execute(body)
 if not self:Allowed('Execute') then return end
 return self.world:RunSnippet(self, body, 'self', nil)
end

function Frame:SetBindingClick(priority, key, target, button)
 local world = self.world
 if world.secureDepth == 0 then error('SetBindingClick called outside the restricted environment', 2) end
 world:SetOverride(self, priority, key, 'CLICK ' .. target .. ':' .. (button or 'LeftButton'))
end

function Frame:ClearBindings()
 local world = self.world
 if world.secureDepth == 0 then error('ClearBindings called outside the restricted environment', 2) end
 world:ClearOverrides(self)
end

-- Cooldown frames.
function Frame:SetSwipeTexture(texture) self.swipe = texture end
function Frame:SetCooldownFromDurationObject(duration) self.cooldownValue = duration end
function Frame:Clear() self.cooldownValue = nil end

-------------------------------------------------------------------------------
-- World
-------------------------------------------------------------------------------

local World = {}
World.__index = World

function World:Log(fmt, ...)
 local line = select('#', ...) > 0 and fmt:format(...) or fmt
 self.output[#self.output + 1] = ('[%5d] %s'):format(self.nowMs, line)
end

function World:Expect(condition, message)
 if condition then
  self:Log('ok: %s', message)
 else
  self.failures = self.failures + 1
  self:Log('EXPECT FAILED: %s', message)
 end
end

local function ErrorText(err) return tostring(err) end

-- Runs fn as insecure code; an error is recorded and swallowed, as the client does.
function World:CallInsecure(fn, ...)
 local depth = self.secureDepth
 self.secureDepth = 0
 local args = Pack(...)
 local ok, err = xpcall(function() return fn(unpack(args, 1, args.n)) end, ErrorText)
 self.secureDepth = depth
 if not ok then self:Log('ERROR %s', err) end
end

-- Runs fn at the current security level, recording (not raising) any error.
function World:Protect(fn)
 local depth = self.secureDepth
 local ok, err = xpcall(fn, ErrorText)
 self.secureDepth = depth
 if not ok then self:Log('ERROR %s', err) end
end

function World:CreateFrame(kind, name, parent, template)
 self.nextId = self.nextId + 1
 local frame = setmetatable({
  world = self, id = self.nextId, kind = kind, name = name, parent = parent,
  template = template or '', shown = true, alpha = 1, scale = 1, width = 0, height = 0,
  level = parent and (parent.level + 1) or 1, mouse = false, points = {},
  attributes = {}, refs = {}, scripts = {}, hooks = {}, events = {},
  children = {}, regions = {}, wraps = {}, clicks = {LeftButtonUp = true},
  native = self.creatingNative,
 }, Frame)
 frame.protected = (template or ''):find('Secure') ~= nil
 if frame.protected and self.lockdown and self.secureDepth == 0 then
  self:Log('WARNING protected frame %s created during lockdown', frame:HarnessLabel())
 end
 if parent then table.insert(parent.children, frame) end
 table.insert(self.frames, frame)
 -- Anonymous frames are labelled by position (parent + child index, or order of
 -- creation for top-level ones), never by a global id, so labels stay stable.
 if not name then
  if parent then
   frame.anonLabel = ('<%s child %d %s>'):format(parent:HarnessLabel(), #parent.children, kind)
  else
   self.anonTop = (self.anonTop or 0) + (frame.native and 0 or 1)
   frame.anonLabel = ('<anon top-level %s %d>'):format(kind, self.anonTop)
  end
 end
 if name then self.env[name] = frame end
 return frame
end

function World:NativeFrame(kind, name, parent, template)
 self.creatingNative = true
 local frame = self:CreateFrame(kind, name, parent, template)
 self.creatingNative = nil
 return frame
end

-- Restricted frame handle, as seen by snippets.
function World:Handle(frame)
 if frame == nil then return nil end
 local handle = self.handles[frame]
 if handle then return handle end
 handle = {}
 for _, method in ipairs(handleMethods) do
  handle[method] = function(_, ...) return frame[method](frame, ...) end
 end
 handle.GetFrameRef = function(_, label) return self:Handle(frame.refs[label]) end
 handle.RunAttribute = function(_, name, ...)
  local body = frame.attributes[name]
  if type(body) ~= 'string' then error('RunAttribute: no snippet ' .. tostring(name), 2) end
  return self:RunSnippet(frame, body, 'self, ...', nil, ...)
 end
 setmetatable(handle, {__index = function(_, key) error('frame handle has no method ' .. tostring(key), 2) end})
 self.handles[frame] = handle
 return handle
end

-- Compiles and runs a restricted snippet. `params` is the snippet's parameter
-- list (the first is always `self`, bound to a handle of `frame`).
function World:RunSnippet(frame, body, params, extra, ...)
 local factory, err = loadstring('return function(' .. params .. ')\n' .. body .. '\nend', '=snippet')
 if not factory then error('snippet compile error: ' .. err, 0) end
 local world = self
 setfenv(factory, setmetatable({}, {
  __index = function(_, key)
   if extra and extra[key] ~= nil then return extra[key] end
   local value = world.restricted[key]
   if value ~= nil then return value end
   if world.restrictedOptional[key] then return nil end
   error('restricted environment has no global ' .. tostring(key), 2)
  end,
  __newindex = function(_, key) error('restricted environment global write: ' .. tostring(key), 2) end,
 }))
 local fn = factory()
 self.secureDepth = self.secureDepth + 1
 local results = Pack(pcall(fn, self:Handle(frame), ...))
 self.secureDepth = self.secureDepth - 1
 if not results[1] then error(results[2], 0) end
 return unpack(results, 2, results.n)
end

function World:AttributeChanged(frame, name, value)
 local template = frame.template
 if template:find('SecureHandlerAttributeTemplate', 1, true) and not name:find('^_') then
  local body = frame.attributes._onattributechanged
  if body then self:RunSnippet(frame, body, 'self, name, value', nil, name, value) end
 end
 if template:find('SecureHandlerStateTemplate', 1, true) then
  local stateid = name:match('^state%-(.+)$')
  local body = stateid and frame.attributes['_onstate-' .. stateid]
  if body then self:RunSnippet(frame, body, 'self, stateid, newstate', nil, stateid, value) end
 end
end

-------------------------------------------------------------------------------
-- Bindings and input
-------------------------------------------------------------------------------

function World:SetOverride(owner, priority, key, action, sticky)
 for i = #self.overrides, 1, -1 do
  local o = self.overrides[i]
  if o.owner == owner and o.key == key then table.remove(self.overrides, i) end
 end
 self.seq = self.seq + 1
 table.insert(self.overrides, {owner = owner, priority = priority and true or false, key = key, action = action, seq = self.seq, sticky = sticky or false})
 self:Log('bind %s %s -> %s%s', owner:HarnessLabel(), key, action, priority and ' (priority)' or '')
end

function World:ClearOverrides(owner)
 local removed = 0
 for i = #self.overrides, 1, -1 do
  if self.overrides[i].owner == owner then table.remove(self.overrides, i); removed = removed + 1 end
 end
 if removed > 0 then self:Log('clear bindings of %s (%d)', owner:HarnessLabel(), removed) end
end

local function Better(a, b)
 if a.sticky ~= b.sticky then return a.sticky end
 if a.priority ~= b.priority then return a.priority end
 return a.seq > b.seq
end

--- The action a key currently resolves to (override first, then base binding).
function World:Resolve(key)
 local best
 for _, o in ipairs(self.overrides) do
  if o.key == key and (not best or Better(o, best)) then best = o end
 end
 if best then return best.action, best end
 return self.bindings[key]
end

--- Base binding (what the Key Bindings UI would set). Fires UPDATE_BINDINGS.
function World:Bind(key, action)
 self.bindings[key] = action
 self:Log('base binding %s -> %s', key, tostring(action))
 self:FireEvent('UPDATE_BINDINGS')
end

--- A test-only override that beats every other binding (simulates a conflict).
function World:StickyOverride(key, action)
 self.stickyOwner = self.stickyOwner or self:NativeFrame('Frame', 'OtherAddonBindingOwner')
 self:SetOverride(self.stickyOwner, true, key, action, true)
end

function World:ModifierHeld(name)
 for _, entry in ipairs(modifierCVars) do
  if entry[1] == name then
   local key = self.cvars[entry[2]]
   return key ~= nil and self.keys[key] == true
  end
 end
 return false
end

function World:IsModifierKey(key)
 for _, entry in ipairs(modifierCVars) do
  if self.cvars[entry[2]] == key then return true end
 end
 return false
end

function World:ModifierPrefix()
 local prefix = ''
 for _, entry in ipairs(modifierCVars) do
  if self:ModifierHeld(entry[1]) then prefix = prefix .. entry[1] .. '-' end
 end
 return prefix
end

-- Something that state drivers depend on changed (combat, a macro condition, or
-- an emulated modifier, i.e. MODIFIER_STATE_CHANGED): the manager updates next
-- frame. Plain gamepad button changes do not wake it; it only sees them on its
-- own updatetime clock.
function World:InputChanged() self.driverTimer = 0 end

function World:Dispatch(action, down)
 local name, button = (action or ''):match('^CLICK (.+):(.+)$')
 if not name then return end
 local frame = self.env[name]
 if type(frame) == 'table' and getmetatable(frame) == Frame then self:Click(frame, button, down) end
end

function World:Press(key)
 if self.keys[key] then return end
 self.keys[key] = true
 if self:IsModifierKey(key) then
  self:InputChanged()
  self:Log('press %s (emulated modifier)', key)
  return
 end
 local prefix = self:ModifierPrefix()
 local action = self:Resolve(prefix .. key)
 if not action and prefix ~= '' then action = self:Resolve(key) end
 self.pressed[key] = action
 self:Log('press %s%s -> %s', prefix, key, action or 'none')
 self:Protect(function() self:Dispatch(action, true) end)
end

function World:Release(key)
 if not self.keys[key] then return end
 self.keys[key] = nil
 if self:IsModifierKey(key) then self:InputChanged() end
 local action = self.pressed[key]
 self.pressed[key] = nil
 self:Log('release %s', key)
 self:Protect(function() self:Dispatch(action, false) end)
end

function World:Click(frame, button, down)
 local kind = down and 'Down' or 'Up'
 if not (frame.clicks['Any' .. kind] or frame.clicks[button .. kind]) then return end
 for _, wrap in ipairs(frame.wraps.OnClick or {}) do
  local header = self:Handle(wrap.header)
  local allow = self:RunSnippet(frame, wrap.pre, 'self, button, down', {control = header, owner = header}, button, down)
  if allow == false then
   self:Log('click %s %s suppressed by wrapped pre-body', frame:HarnessLabel(), kind:lower())
   return
  end
 end
 if frame.template:find('SecureHandlerClickTemplate', 1, true) then
  local body = frame.attributes._onclick
  if body then self:RunSnippet(frame, body, 'self, button, down', nil, button, down) end
 end
 if frame.template:find('SecureActionButtonTemplate', 1, true) then
  local onDown = frame.attributes.useOnKeyDown and true or false
  if onDown ~= down then return end
  if frame.attributes.type == 'action' then
   self:Log('CAST action slot %s via %s', Format(frame.attributes.action), frame:HarnessLabel())
  end
 end
end

-------------------------------------------------------------------------------
-- State driver manager
-------------------------------------------------------------------------------

function World:EvaluateCondition(token)
 token = token:match('^%s*(.-)%s*$')
 if token == '' or token:find('^@') then return true end
 local negate = false
 if token:find('^no') and token ~= 'nocombat' then negate = true; token = token:sub(3)
 elseif token == 'nocombat' then negate = true; token = 'combat' end
 local name, arg = token:match('^([^:]+):?(.*)$')
 local result
 if name == 'combat' then result = self.combat
 elseif name == 'mod' then
  if arg == '' then
   result = self:ModifierPrefix() ~= ''
  else
   result = false
   for mod in arg:gmatch('[^/]+') do
    if self:ModifierHeld(mod:upper()) then result = true end
   end
  end
 elseif self.conditions[name] ~= nil then result = self.conditions[name]
 else error('macro condition not modelled: ' .. token) end
 if negate then return not result end
 return result
end

function World:EvaluateMacro(macro)
 for clause in (macro .. ';'):gmatch('([^;]*);') do
  local rest = clause:match('^%s*(.-)%s*$')
  local groups = {}
  while rest:sub(1, 1) == '[' do
   local group, after = rest:match('^%[([^%]]*)%]%s*(.*)$')
   groups[#groups + 1] = group
   rest = after
  end
  local matched = #groups == 0
  for _, group in ipairs(groups) do
   local all = true
   for token in (group .. ','):gmatch('([^,]*),') do
    if not self:EvaluateCondition(token) then all = false end
   end
   if all then matched = true end
  end
  if matched then return rest end
 end
end

function World:ApplyDriver(driver)
 local value = self:EvaluateMacro(driver.macro)
 if value == 'nil' then value = nil else value = tonumber(value) or value end
 local attribute = driver.kind == 'state' and ('state-' .. driver.name) or driver.name
 if driver.frame.attributes[attribute] ~= value then
  self.secureDepth = self.secureDepth + 1
  local ok, err = pcall(driver.frame.SetAttribute, driver.frame, attribute, value)
  self.secureDepth = self.secureDepth - 1
  if not ok then error(err, 0) end
 end
end

function World:RegisterDriver(kind, frame, name, macro)
 if not frame:Allowed('Register' .. kind .. 'Driver') then return end
 self:UnregisterDriver(kind, frame, name, true)
 local driver = {kind = kind, frame = frame, name = name, macro = macro}
 table.insert(self.drivers, driver)
 self:Log('register %s driver %s %s = %q', kind, frame:HarnessLabel(), name, macro)
 self:ApplyDriver(driver)
end

function World:UnregisterDriver(kind, frame, name, quiet)
 if not quiet and not frame:Allowed('Unregister' .. kind .. 'Driver') then return end
 for i = #self.drivers, 1, -1 do
  local d = self.drivers[i]
  if d.kind == kind and d.frame == frame and d.name == name then
   table.remove(self.drivers, i)
   if not quiet then self:Log('unregister %s driver %s %s', kind, frame:HarnessLabel(), name) end
  end
 end
end

function World:UpdateTime()
 local value = tonumber(self.env.SecureStateDriverManager.attributes.updatetime)
 return value or 0.2
end

function World:UpdateDrivers()
 local list = {}
 for i, d in ipairs(self.drivers) do list[i] = d end
 for _, d in ipairs(list) do self:ApplyDriver(d) end
end

-------------------------------------------------------------------------------
-- Time and simulation helpers
-------------------------------------------------------------------------------

local stepMs = 5

function World:Step()
 self.nowMs = self.nowMs + stepMs
 self.driverTimer = self.driverTimer - stepMs
 if self.driverTimer <= 0 then
  self:Protect(function() self:UpdateDrivers() end)
  self.driverTimer = math.floor(self:UpdateTime() * 1000 + .5)
 end
 for _, frame in ipairs(self.frames) do
  if frame.scripts.OnUpdate and frame:IsVisible() then frame:Fire('OnUpdate', stepMs / 1000) end
 end
end

function World:Advance(ms)
 for _ = 1, math.ceil(ms / stepMs) do self:Step() end
end

function World:FireEvent(event, ...)
 local args = Pack(...)
 local shown = {}
 for i = 1, args.n do shown[i] = Format(args[i]) end
 self:Log('event %s%s', event, args.n > 0 and (' ' .. table.concat(shown, ' ')) or '')
 for _, frame in ipairs(self.frames) do
  if frame.events[event] then frame:Fire('OnEvent', event, unpack(args, 1, args.n)) end
 end
end

function World:EnterCombat()
 self.combat = true
 self:FireEvent('PLAYER_REGEN_DISABLED')
 self.lockdown = true
 self:InputChanged()
 self:Log('-- lockdown on')
end

--- Edge case: lockdown starts and the state drivers update before the addon
--- sees PLAYER_REGEN_DISABLED.
function World:EnterCombatDriverFirst()
 self.combat = true
 self.lockdown = true
 self:Log('-- lockdown on (drivers update before the event)')
 self:Protect(function() self:UpdateDrivers() end)
 self:FireEvent('PLAYER_REGEN_DISABLED')
 self:InputChanged()
end

function World:LeaveCombat()
 self.combat = false
 self.lockdown = false
 self:Log('-- lockdown off')
 self:FireEvent('PLAYER_REGEN_ENABLED')
 self:InputChanged()
end

function World:SetCondition(name, value)
 self.conditions[name] = value
 self:Log('condition %s = %s', name, tostring(value))
 self:InputChanged()
end

function World:SetCVar(name, value)
 self.cvars[name] = value
 self:FireEvent('CVAR_UPDATE', name, value)
end

function World:Slash(text)
 self:Log('slash /extrabars %s', text)
 self:CallInsecure(self.env.SlashCmdList.GAMEPADEXTRABARS, text)
end

function World:SetPage(page)
 self.page = page
 self:Log('native page = %d', page)
end

function World:OpenEditMode()
 self:CallInsecure(function() self.env.EditModeManagerFrame:Show() end)
end

function World:CloseEditMode()
 self:CallInsecure(function() self.env.EditModeManagerFrame:Hide() end)
end

--- Simulates a mouse drag of a named frame so its center ends at (x, y).
function World:DragFrame(name, x, y)
 local frame = self.env[name]
 if not frame:IsVisible() or not frame.mouse then self:Log('drag %s ignored (not visible or no mouse)', name) return end
 self:Log('drag %s to %s,%s', name, Number(x), Number(y))
 frame:Fire('OnDragStart', 'LeftButton')
 if frame.moving then frame.points = {CENTER = {rel = self.env.UIParent, relPoint = 'BOTTOMLEFT', x = x, y = y}} end
 frame:Fire('OnDragStop')
end

--- The icon cells of a display: child frames with an OnEnter script, in creation order.
function World:Cells(name)
 local cells = {}
 for _, child in ipairs(self.env[name].children) do
  if child.scripts.OnEnter then cells[#cells + 1] = child end
 end
 return cells
end

function World:CellScript(name, index, script, ...)
 local cell = self:Cells(name)[index]
 if not cell:IsVisible() or not cell.mouse then
  self:Log('%s on %s cell %d ignored (not visible or no mouse)', script, name, index)
  return
 end
 self:Log('%s on %s cell %d', script, name, index)
 cell:Fire(script, ...)
end

function World:SetAction(slot, info)
 self.actions[slot] = info
 self:Log('action slot %d = %s', slot, info and (info.texture or '?') or 'empty')
end

-------------------------------------------------------------------------------
-- Snapshot
-------------------------------------------------------------------------------

function World:DumpFrame(frame, indent, out)
 local parts = {frame:HarnessLabel(), frame.kind}
 if frame.template ~= '' then parts[#parts + 1] = '[' .. frame.template .. ']' end
 parts[#parts + 1] = ('shown=%s visible=%s'):format(tostring(frame.shown), tostring(frame:IsVisible()))
 if frame.alpha ~= 1 then parts[#parts + 1] = 'alpha=' .. Number(frame.alpha) end
 if frame.scale ~= 1 then parts[#parts + 1] = 'scale=' .. Number(frame.scale) end
 if frame.mouse then parts[#parts + 1] = 'mouse' end
 if frame.width ~= 0 or frame.height ~= 0 then parts[#parts + 1] = ('size=%sx%s'):format(Number(frame.width), Number(frame.height)) end
 if next(frame.points) then parts[#parts + 1] = 'at ' .. FormatPoints(frame.points) end
 if frame.cooldownValue ~= nil then parts[#parts + 1] = 'cooldown=' .. Format(frame.cooldownValue) end
 out[#out + 1] = indent .. table.concat(parts, ' ')
 for _, name in ipairs(SortedKeys(frame.attributes)) do
  out[#out + 1] = indent .. '  @' .. name .. ' = ' .. Format(frame.attributes[name])
 end
 for _, name in ipairs(SortedKeys(frame.refs)) do
  out[#out + 1] = indent .. '  &' .. name .. ' -> ' .. frame.refs[name]:HarnessLabel()
 end
 local scripts = {}
 for name in pairs(frame.scripts) do scripts[#scripts + 1] = name end
 for name, list in pairs(frame.hooks) do if #list > 0 then scripts[#scripts + 1] = name .. '(hook)' end end
 table.sort(scripts)
 if #scripts > 0 then out[#out + 1] = indent .. '  scripts: ' .. table.concat(scripts, ' ') end
 local events = SortedKeys(frame.events)
 if #events > 0 then out[#out + 1] = indent .. '  events: ' .. table.concat(events, ' ') end
 for _, list in pairs(frame.wraps) do
  for _, wrap in ipairs(list) do out[#out + 1] = indent .. '  wrap OnClick by ' .. wrap.header:HarnessLabel() .. ' ' .. Format(wrap.pre) end
 end
 for _, region in ipairs(frame.regions) do
  local r = {region.kind}
  if region.layer then r[#r + 1] = region.layer end
  if not region.shown then r[#r + 1] = 'hidden' end
  if region.alpha ~= 1 then r[#r + 1] = 'alpha=' .. Number(region.alpha) end
  if region.atlas then r[#r + 1] = 'atlas=' .. region.atlas end
  if region.texture then r[#r + 1] = 'texture=' .. Format(region.texture) end
  if region.text then r[#r + 1] = 'text=' .. Format(region.text) end
  if region.width then r[#r + 1] = ('size=%sx%s'):format(Number(region.width), Number(region.height or 0)) end
  if region.masks > 0 then r[#r + 1] = 'masks=' .. region.masks end
  if next(region.points) then r[#r + 1] = 'at ' .. FormatPoints(region.points) end
  out[#out + 1] = indent .. '  - ' .. table.concat(r, ' ')
 end
 for _, child in ipairs(frame.children) do
  if not child.name then self:DumpFrame(child, indent .. '    ', out) end
 end
end

function World:Snapshot(label)
 local out = {}
 out[#out + 1] = ('== snapshot: %s (t=%d combat=%s lockdown=%s) =='):format(label, self.nowMs, tostring(self.combat), tostring(self.lockdown))
 out[#out + 1] = 'bindings:'
 local keys = {}
 for _, o in ipairs(self.overrides) do keys[o.key] = true end
 for key in pairs(self.bindings) do keys[key] = true end
 for _, key in ipairs(SortedKeys(keys)) do
  local action, o = self:Resolve(key)
  local detail = o and (' [override by ' .. o.owner:HarnessLabel() .. (o.priority and ', priority' or '') .. ']') or ' [base]'
  local name = (action or ''):match('^CLICK (.+):')
  local target = name and self.env[name]
  if type(target) == 'table' and target.attributes and target.attributes.action then
   detail = detail .. ' fires slot ' .. Format(target.attributes.action)
  end
  out[#out + 1] = '  ' .. key .. ' -> ' .. tostring(action) .. detail
 end
 out[#out + 1] = 'drivers:'
 local drivers = {}
 for _, d in ipairs(self.drivers) do
  drivers[#drivers + 1] = ('  %s %s %s = %q'):format(d.frame:HarnessLabel(), d.kind, d.name, d.macro)
 end
 table.sort(drivers)
 for _, line in ipairs(drivers) do out[#out + 1] = line end
 out[#out + 1] = '  manager updatetime = ' .. Format(self.env.SecureStateDriverManager.attributes.updatetime)
 out[#out + 1] = 'native:'
 for _, name in ipairs({'leftBar', 'rightBar', 'stanceBar', 'mainBar'}) do
  out[#out + 1] = ('  %s focus alpha = %s'):format(name, Number(self.bars[name].BackgroundFocus.alpha))
 end
 out[#out + 1] = '  tooltip owner = ' .. (self.env.GameTooltip.owner and self.env.GameTooltip.owner:HarnessLabel() or 'none')
 out[#out + 1] = '  cursor = ' .. tostring(self.cursor)
 out[#out + 1] = 'saved variables:'
 local db = self.env.GamepadExtraBarsDB
 if type(db) == 'table' then Serialize(db, '  ', out) else out[#out + 1] = '  ' .. Format(db) end
 out[#out + 1] = 'frames:'
 local frames = {}
 for _, frame in ipairs(self.frames) do
  if not frame.native and (frame.name or not frame.parent) then frames[#frames + 1] = frame end
 end
 table.sort(frames, function(a, b)
  if (a.name ~= nil) ~= (b.name ~= nil) then return a.name ~= nil end
  if a.name then return a.name < b.name end
  return a.id < b.id
 end)
 for _, frame in ipairs(frames) do self:DumpFrame(frame, '  ', out) end
 for _, line in ipairs(out) do self.output[#self.output + 1] = line end
end

-------------------------------------------------------------------------------
-- Construction: globals the addon sees
-------------------------------------------------------------------------------

local luaGlobals = {
 'assert', 'error', 'ipairs', 'next', 'pairs', 'pcall', 'select', 'tonumber', 'tostring',
 'type', 'unpack', 'xpcall', 'rawget', 'rawset', 'setmetatable', 'getmetatable',
 'math', 'string', 'table',
}

function World:BuildNative(options)
 local world, env = self, self.env
 local UIParent = self:NativeFrame('Frame', 'UIParent')
 UIParent.width, UIParent.height = options.screenWidth or 1600, options.screenHeight or 900

 local manager = self:NativeFrame('Frame', 'SecureStateDriverManager', nil, 'SecureFrameTemplate')
 manager.attributes.updatetime = 0.2

 self.bars = {}
 local function Bar(name, base)
  local bar = self:NativeFrame('Frame', nil, UIParent)
  bar.barName = name
  bar.HarnessLabel = function() return 'native ' .. name end
  bar.BackgroundFocus = bar:CreateTexture(nil, 'BACKGROUND')
  bar.buttons = {}
  for i = 1, 8 do
   local button = {SlotArt = bar:CreateTexture(nil, 'BACKGROUND')}
   button.SlotArt:SetAtlas(('native-%s-slot%d'):format(name, i))
   function button:GetGamepadPageUnitSlotID() return base + i end
   bar.buttons[i] = button
  end
  function bar:GetActionButtonByIndex(i) return self.buttons[i] end
  self.bars[name] = bar
  return bar
 end
 local leftBar, rightBar, stanceBar, mainBar = Bar('leftBar', 0), Bar('rightBar', 8), Bar('stanceBar', 16), Bar('mainBar', 24)
 function stanceBar:IsBarActivelyOverridingActionBar(bar) return world.stanceOverriding and bar == leftBar end

 local page = {actionBars = {leftBar = leftBar, rightBar = rightBar, stanceBar = stanceBar}}
 function page:GetCurrentPage() return world.page end
 setmetatable(page, {__index = function(_, key)
  if key ~= 'activeBar' then return nil end
  if world.keys.PADLTRIGGER and not world.keys.PADRTRIGGER then return world.stanceActive and stanceBar or leftBar end
  if world.keys.PADRTRIGGER and not world.keys.PADLTRIGGER then return rightBar end
  return mainBar
 end})

 local main = self:NativeFrame('Frame', 'GamepadMainActionBarFrame', UIParent)
 main.PageUnit = page
 main.editModeActive = false
 main.showHighlight = options.showHighlight ~= false

 env.GamepadActionBarBindingUtil = {
  GetGamepadStorageSlotIndexFromPageAndPageUnitSlotID = function(p, id) return p * 100 + id end,
 }
 env.C_GamepadUI = {IsValidGamepadActionStorageSlotIndex = function() return true end}
 env.GamepadSharedUtility = {InputBindingManager = {
  IsOnlyCoreBindingSetActive = function() return world.coreBindingsOnly end,
 }}
 env.GamepadMode = {
  IsLeftModifierDown = function() return world.keys.PADLTRIGGER == true end,
  IsRightModifierDown = function() return world.keys.PADRTRIGGER == true end,
 }

 local nav = self:NativeFrame('Frame', 'SmartNavigation', UIParent)
 nav.shown = false
 local navButton = self:NativeFrame('Frame', nil, UIParent)
 function nav:GetCurrentButton() return navButton end

 -- EditModeManagerFrame's own OnShow/OnHide enter/exit Edit Mode on every
 -- registered system before any addon hook runs; the gamepad main bar is one
 -- (EditModeGamepadMainActionBarSystemMixin:OnEditModeEnter sets editModeActive).
 -- Source: wow-ui-source@forever 1.60.1.71139, Blizzard_EditMode/Shared/
 -- EditModeManager.lua:128-146 and EditModeSystemTemplates.lua:1264-1276.
 local editMode = self:NativeFrame('Frame', 'EditModeManagerFrame', UIParent)
 editMode.shown = false
 editMode:SetScript('OnShow', function()
  if not world.options.editModeSparesNativeBar then main.editModeActive = true end
 end)
 editMode:SetScript('OnHide', function() main.editModeActive = false end)

 local tooltip = {owner = nil}
 function tooltip:SetOwner(owner) self.owner = owner end
 function tooltip:IsOwned(owner) return self.owner == owner end
 function tooltip:Hide() if self.owner then world:Log('tooltip hidden') end self.owner = nil end
 function tooltip:SetAction(slot) world:Log('tooltip shows action slot %s', Format(slot)) return true end
 env.GameTooltip = tooltip
 env.GameTooltip_SetDefaultAnchor = function(tt, owner) tt.owner = owner end
end

function World:BuildAPI()
 local world, env = self, self.env
 env.print = function(...)
  local parts = {}
  for i = 1, select('#', ...) do parts[i] = tostring((select(i, ...))) end
  world:Log('PRINT %s', table.concat(parts, ' '))
 end
 env.CreateFrame = function(kind, name, parent, template) return world:CreateFrame(kind, name, parent, template) end
 env.InCombatLockdown = function() return world.lockdown end
 env.GetTime = function() return world.nowMs / 1000 end
 env.IsKeyDown = function(key) return world.keys[key] == true end
 env.GetCurrentKeyBoardFocus = function() return world.keyboardFocus end
 env.C_CVar = {
  GetCVar = function(name) return world.cvars[name] end,
  GetCVarBool = function(name) return world.cvars[name] == '1' end,
 }
 env.C_GamePad = {ButtonBindingToIndex = function(key)
  if world.hiddenButtons[key] then return nil end
  return buttonIndex[key]
 end}
 env.SlashCmdList = {}

 env.RegisterStateDriver = function(frame, state, macro) world:RegisterDriver('state', frame, state, macro) end
 env.UnregisterStateDriver = function(frame, state) world:UnregisterDriver('state', frame, state) end
 env.RegisterAttributeDriver = function(frame, attribute, macro) world:RegisterDriver('attribute', frame, attribute, macro) end
 env.UnregisterAttributeDriver = function(frame, attribute) world:UnregisterDriver('attribute', frame, attribute) end
 env.SecureHandlerWrapScript = function(frame, script, header, pre)
  if not frame:Allowed('SecureHandlerWrapScript') then return end
  frame.wraps[script] = frame.wraps[script] or {}
  table.insert(frame.wraps[script], {header = header, pre = pre})
 end

 env.SetOverrideBindingClick = function(owner, priority, key, buttonName, mouseButton)
  if world.lockdown and world.secureDepth == 0 then world:Log('BLOCKED SetOverrideBindingClick %s', key) return end
  world:SetOverride(owner, priority, key, 'CLICK ' .. buttonName .. ':' .. (mouseButton or 'LeftButton'))
 end
 env.ClearOverrideBindings = function(owner)
  if world.lockdown and world.secureDepth == 0 then world:Log('BLOCKED ClearOverrideBindings') return end
  world:ClearOverrides(owner)
 end
 env.GetBindingAction = function(key, checkOverride)
  if checkOverride then return world:Resolve(key) or '' end
  return world.bindings[key] or ''
 end
 env.GetBindingKey = function(action)
  local found = {}
  for _, key in ipairs(SortedKeys(world.bindings)) do
   if world.bindings[key] == action then found[#found + 1] = key end
  end
  return found[1], found[2]
 end

 local function Info(slot) return world.actions[slot] end
 env.C_ActionBar = {
  HasAction = function(slot) return Info(slot) ~= nil end,
  GetActionTexture = function(slot) local i = Info(slot) return i and i.texture end,
  UsesActionText = function(slot) local i = Info(slot) return i ~= nil and i.text ~= nil end,
  GetActionText = function(slot) local i = Info(slot) return i and i.text end,
  GetActionDisplayCount = function(slot) local i = Info(slot) return i and i.count or '' end,
  GetActionCooldownDuration = function(slot) local i = Info(slot) return i and i.cooldown end,
 }
 env.GetCursorInfo = function() return world.cursor end
 env.PlaceAction = function(slot)
  world:Log('PlaceAction %s (cursor %s)', Format(slot), tostring(world.cursor))
  world.actions[slot] = {texture = world.cursor}
  world.cursor = nil
  world:FireEvent('ACTIONBAR_SLOT_CHANGED', slot)
 end
 env.PickupAction = function(slot, copy)
  world:Log('PickupAction %s copy=%s', Format(slot), tostring(copy))
  local info = world.actions[slot]
  world.cursor = info and info.texture or nil
  if not copy then world.actions[slot] = nil end
  world:FireEvent('ACTIONBAR_SLOT_CHANGED', slot)
 end
 env.Settings = {GetValue = function(name) return world.clientSettings[name] end}
 env.IsModifiedClick = function() return world.modifiedClick end
 env.IsAnyIconSelectorPopupFrameShown = function() return false end
end

--- Creates a fresh client. Options:
---   addonDir          path to the addon folder (required)
---   db                saved variables to preload (GamepadExtraBarsDB)
---   noGamepadState    GetGamePadState is missing from the restricted environment
---   hiddenButtons     {key = true} that ButtonBindingToIndex cannot resolve
---   editModeSparesNativeBar  hypothetical: Edit Mode leaves the native bar's
---                     editModeActive false (the real client sets it); only
---                     used to reach the flyout drag/save code paths
---   screenWidth/Height
function M.New(options)
 local world = setmetatable({
  options = options, output = {}, failures = 0, nowMs = 0, driverTimer = 0,
  frames = {}, handles = {}, nextId = 0, secureDepth = 0,
  combat = false, lockdown = false, keys = {}, pressed = {},
  conditions = {dead = false, vehicleui = false, overridebar = false, possessbar = false, petbattle = false},
  cvars = {InputDeviceInterfaceStyle = '1', GamePadEmulateAlt = 'NONE', GamePadEmulateCtrl = 'NONE', GamePadEmulateShift = 'NONE', UberTooltips = '1'},
  overrides = {}, bindings = {}, seq = 0, drivers = {},
  actions = {}, page = 1, coreBindingsOnly = true, keyboardFocus = nil, cursor = nil,
  clientSettings = {lockActionBars = false}, modifiedClick = false,
  hiddenButtons = options.hiddenButtons or {},
 }, World)

 local env = {}
 for _, name in ipairs(luaGlobals) do env[name] = _G[name] end
 -- Deterministic pairs: the client's iteration order is arbitrary, and LuaJIT's
 -- varies with process state, so the addon sees keys in sorted order. A
 -- refactor that iterates the same tables therefore produces the same trace.
 env.pairs = SortedPairs
 env._G = env
 world.env = env

 world.restricted = {
  ceil = math.ceil, floor = math.floor, tonumber = tonumber, tostring = tostring, type = type,
  GetGamePadState = not options.noGamepadState and function()
   local buttons = {}
   for name, index in pairs(buttonIndex) do buttons[index + 1] = world.keys[name] == true end
   for i = 1, buttonCount do if buttons[i] == nil then buttons[i] = false end end
   return {buttons = buttons}
  end or nil,
 }
 world.restrictedOptional = {GetGamePadState = true}

 world:BuildAPI()
 world:BuildNative(options)

 -- Page 3 slots of both trigger banks start with something on them.
 for i = 1, 8 do
  world.actions[300 + i] = {texture = 'icon-left-' .. i}
  world.actions[308 + i] = {texture = 'icon-right-' .. i}
 end
 world.actions[302].text = 'Macro'
 world.actions[303].count = 5
 return world
end

--- Loads the addon's .toc files into this world (files only; no events).
function World:LoadAddon()
 local dir = self.options.addonDir
 local addon = dir:match('([^/]+)/*$')
 self.addonName = addon
 self.ns = {}
 local toc = assert(io.open(dir .. '/' .. addon .. '.toc', 'r'))
 local files = {}
 for line in toc:lines() do
  line = line:match('^%s*(.-)%s*$')
  if line ~= '' and not line:find('^#') then files[#files + 1] = line end
 end
 toc:close()
 for _, file in ipairs(files) do
  if file:find('%.lua$') then
   local handle = assert(io.open(dir .. '/' .. file, 'r'))
   local source = handle:read('*a')
   handle:close()
   local chunk = assert(loadstring(source, '@' .. addon .. '/' .. file))
   setfenv(chunk, self.env)
   self:CallInsecure(chunk, addon, self.ns)
  end
 end
 -- The file list is not logged: a refactor that moves code between files must
 -- still produce identical recordings.
 self:Log('loaded %s', addon)
end

--- Saved variables arrive, then the login event sequence runs.
function World:Login()
 if self.options.db then self.env.GamepadExtraBarsDB = self.options.db end
 self:FireEvent('ADDON_LOADED', self.addonName)
 self:FireEvent('PLAYER_LOGIN')
 self:FireEvent('PLAYER_ENTERING_WORLD', true, false)
 self:Advance(50)
end

function World:Output() return table.concat(self.output, '\n') .. '\n' end

M.World = World
return M
