-- run.lua: characterization harness for gamepad-quick-bars.
--
--   luajit tests/quick-bars/run.lua                 compare every scenario to its golden file
--   luajit tests/quick-bars/run.lua --update        rewrite the golden files
--   luajit tests/quick-bars/run.lua boot combat_guard   only these scenarios
--   luajit tests/quick-bars/run.lua --addon <dir>   run against another copy of the addon
--   luajit tests/quick-bars/run.lua --golden <dir>  use another golden directory
--
-- Blizzard's secure handler code is fetched into framexml/cache/ on first run
-- (see framexml/fetch.sh). Golden files live in golden/. On a mismatch the actual output is written to
-- out/<scenario>.txt and a unified diff is printed. Any failed Expect() also
-- fails the run, independent of the golden files.

local here = (arg[0]:match('^(.*)/[^/]*$') or '.')
package.path = here .. '/?.lua;' .. package.path

local wow = require('wow')
local scenarios = require('scenarios')

local update = false
local addonDir = here .. '/../../gamepad-quick-bars'
local goldenDir = here .. '/golden'
local framexmlDir = here .. '/framexml/cache'
local only = {}
local i = 1
while i <= #arg do
 local a = arg[i]
 if a == '--update' then update = true
 elseif a == '--addon' then i = i + 1; addonDir = arg[i]
 elseif a == '--golden' then i = i + 1; goldenDir = arg[i]
 else only[a] = true end
 i = i + 1
end

local function ReadFile(path)
 local handle = io.open(path, 'r')
 if not handle then return nil end
 local text = handle:read('*a')
 handle:close()
 return text
end

local function WriteFile(path, text)
 local handle = assert(io.open(path, 'w'))
 handle:write(text)
 handle:close()
end

os.execute('mkdir -p "' .. goldenDir .. '" "' .. here .. '/out"')

-- Blizzard's restricted-environment files (downloaded once, checksum-verified).
if os.execute('sh "' .. here .. '/framexml/fetch.sh"') ~= 0 then
 print('could not fetch or verify the Blizzard FrameXML files (see framexml/fetch.sh)')
 os.exit(2)
end

local ran, failed, expectFailures = 0, 0, 0
for _, scenario in ipairs(scenarios) do
 if next(only) == nil or only[scenario.name] then
  ran = ran + 1
  local options = {addonDir = addonDir, framexmlDir = framexmlDir}
  for k, v in pairs(scenario.options) do options[k] = v end
  local world = wow.New(options)
  local ok, err = xpcall(function() scenario.run(world) end, debug.traceback)
  if not ok then world:Log('HARNESS ERROR %s', err) end
  local output = world:Output()
  local errors = 0
  for _ in output:gmatch('%] ERROR ') do errors = errors + 1 end
  local golden = goldenDir .. '/' .. scenario.name .. '.txt'
  local status
  if update then
   WriteFile(golden, output)
   status = 'updated'
  else
   local expected = ReadFile(golden)
   if expected == output then
    status = 'ok'
   else
    failed = failed + 1
    local actual = here .. '/out/' .. scenario.name .. '.txt'
    WriteFile(actual, output)
    status = expected and 'DIFFERS' or 'NO GOLDEN'
    if expected then
     local diff = io.popen('diff -u "' .. golden .. '" "' .. actual .. '"')
     io.write(diff:read('*a'))
     diff:close()
    end
   end
  end
  if world.failures > 0 or not ok then expectFailures = expectFailures + 1 end
  print(('%-40s %-9s expect-failures=%d errors=%d'):format(scenario.name, status, world.failures, errors))
 end
end

print(('%d scenarios, %d differ from golden, %d with failed expectations'):format(ran, failed, expectFailures))
os.exit((failed > 0 or expectFailures > 0) and 1 or 0)
