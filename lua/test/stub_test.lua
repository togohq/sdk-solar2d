local h = require("harness")
local test, eq = h.test, h.eq

-- The Simulator's plugin_togohq.lua is togohq.lua wrapped as `api`, then
-- stub.lua: built here exactly as build.sh builds it.
local function simulatorModule()
  local api = assert(io.open(API_PATH)):read("*a")
  local stub = assert(io.open(STUB_PATH)):read("*a")
  local source = "local function api(...)\n" .. api .. "\nend\n" .. stub
  local lines = {}
  local saved = print
  print = function(line) lines[#lines + 1] = line end
  local togo = assert(loadstring(source, "=plugin_togohq.lua"))()
  return togo, lines, function() print = saved end
end

test("in the Simulator every call works, sends nothing, and says so once", function()
  local togo, lines, restore = simulatorModule()
  togo.init{ writeKey = "togo_pkt_x", consent = "pending" }
  togo.track("a", { b = 1 })
  togo.identify("u")
  togo.setPersonProperties{ email = "e@x.co" }
  togo.reset()
  togo.setConsent("granted")
  local consent = togo.getConsent()
  local session = togo.getSessionId()
  local flushed = false
  togo.flush(function() flushed = true end)
  restore()
  local said = 0
  for _, line in ipairs(lines) do
    if string.find(line, "sends events only from a device build", 1, true) then said = said + 1 end
  end
  eq(said, 1, "said once")
  eq(consent, "granted")
  eq(session, nil)
  eq(flushed, true, "a flush callback still runs")
end)
