-- Run every *_test.lua beside this file under plain Lua 5.1 and exit non-zero
-- on any failure: `lua test/run.lua` from sdks/solar2d/lua.
local here = arg[0]:match("^(.*)/[^/]*$") or "."
package.path = here .. "/?.lua;" .. package.path
API_PATH = here .. "/../togohq.lua"
BRIDGE_PATH = here .. "/../simulator-bridge.lua"
-- sdks/scenarios: beside sdks/solar2d here, and at the root of the plugin's own
-- repository, which ships it as scenarios/.
for _, path in ipairs({ here .. "/../../../scenarios", here .. "/../../scenarios" }) do
  local file = io.open(path .. "/expected/bounce.json")
  if file then
    file:close()
    SCENARIOS_PATH = path
    break
  end
end
assert(SCENARIOS_PATH, "the golden batches are missing: sdks/scenarios is neither beside sdks/solar2d nor at scenarios/")

local harness = require("harness")
for _, file in ipairs({ "togohq_test.lua", "simulator_bridge_test.lua" }) do
  assert(loadfile(here .. "/" .. file))()
end

local failed = 0
for _, t in ipairs(harness.tests) do
  local ok, err = pcall(t.fn)
  if ok then
    print("ok   " .. t.name)
  else
    failed = failed + 1
    print("FAIL " .. t.name .. "\n     " .. tostring(err))
  end
end
print(string.format("%d tests, %d failed", #harness.tests, failed))
os.exit(failed == 0 and 0 or 1)
