local h = require("harness")
local test, eq, same = h.test, h.eq, h.same
local API = API_PATH

test("init passes the plain options, its name and version, and the wire consent", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "togo_pkt_x", endpoint = "http://127.0.0.1:1", sessionTimeoutSeconds = 600,
    consent = "pending", consentBufferMaxEvents = 5, appVersion = "4.2", appBuild = "42",
    defaultProperties = { surface = "game" } }
  local o = fake.options
  eq(o.writeKey, "togo_pkt_x", "writeKey")
  eq(o.endpoint, "http://127.0.0.1:1", "endpoint")
  eq(o.sessionTimeoutSeconds, 600, "timeout")
  eq(o.consent, "pending", "consent")
  eq(o.consentBufferMaxEvents, 5, "buffer")
  eq(o.appVersion, "4.2", "appVersion")
  eq(o.appBuild, "42", "appBuild")
  same(o.defaultProperties, { surface = "game" }, "defaultProperties")
  eq(o.sdkName, "sdk-solar2d", "sdkName")
  eq(o.sdkVersion, togo.VERSION, "sdkVersion")
  eq(o.onError, nil, "onError never reaches the bridge")
  eq(type(fake.dispatch), "function", "dispatch")
end)

test("the calls that send an event return the id the native SDK gives", function()
  local togo = h.load(API)
  eq(togo.track("a"), nil, "before init")
  togo.init{ writeKey = "k" }
  eq(togo.track("a"), "id-track")
  eq(togo.identify("u"), "id-identify")
  eq(togo.setPersonProperties{ set = { plan = "pro" } }, "id-setPersonProperties")
end)

test("consent is spelled the Solar2D way and mapped both ways", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k", consent = "notRequired" }
  eq(fake.options.consent, "not_required")
  togo.setConsent("granted")
  eq(fake.consent, "granted")
  eq(togo.getConsent(), "granted")
  togo.setConsent("denied")
  eq(togo.getConsent(), "denied")
  fake.consent = "not_required"
  eq(togo.getConsent(), "notRequired")
end)

test("a consent the SDK does not know changes nothing and says so", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k", consent = "yes" }
  eq(fake.options.consent, nil, "init ignores it")
  togo.setConsent("not_required")
  eq(#h.callsNamed(fake, "setConsent"), 0, "the wire spelling is not the Lua one")
  eq(h.linesMatching(fake, "notRequired, pending, granted or denied"), 2)
end)

test("a second init is ignored and said", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "a" }
  togo.init{ writeKey = "b" }
  eq(#h.callsNamed(fake, "setup"), 1)
  eq(fake.options.writeKey, "a")
  eq(h.linesMatching(fake, "called again and ignored"), 1)
end)

test("an option of the wrong type or an unknown one is ignored, never thrown", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k", sessionTimeoutSeconds = "30", sessionTimeout = 5, onError = "x" }
  eq(fake.options.sessionTimeoutSeconds, nil)
  eq(fake.options.sessionTimeout, nil)
  eq(h.linesMatching(fake, 'option "sessionTimeoutSeconds" must be a number'), 1)
  eq(h.linesMatching(fake, 'no option "sessionTimeout"'), 1)
  eq(h.linesMatching(fake, 'option "onError" must be a function'), 1)
end)

test("a fractional session timeout is whole seconds, rounded up, the same on both platforms", function()
  for _, case in ipairs({ { 0.5, 1 }, { 90.2, 91 }, { 1800, 1800 }, { 0, 0 }, { -3.5, -3.5 } }) do
    local togo, fake = h.load(API)
    togo.init{ writeKey = "k", sessionTimeoutSeconds = case[1] }
    eq(fake.options.sessionTimeoutSeconds, case[2], tostring(case[1]))
  end
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k", sessionTimeoutSeconds = 0 / 0 }
  eq(fake.options.sessionTimeoutSeconds, nil, "NaN is ignored")
  eq(h.linesMatching(fake, "must be a finite number"), 1)
end)

test("init without a table sets nothing up, and the next calls say so once", function()
  local togo, fake = h.load(API)
  togo.init("togo_pkl_x")
  togo.track("a")
  togo.track("b")
  eq(#fake.calls, 0)
  eq(h.linesMatching(fake, "before togo.init()"), 1)
end)

test("a missing write key reaches the native SDK as empty, which refuses it there", function()
  local togo, fake = h.load(API)
  togo.init{}
  eq(fake.options.writeKey, "")
end)

test("track sends the name and a plain property map", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k" }
  togo.track("level_complete", { level = 3, stars = 2.5, perfect = true, world = "jungle" })
  local call = h.callsNamed(fake, "track")[1]
  eq(call.args[1], "level_complete")
  same(call.args[2], { level = 3, stars = 2.5, perfect = true, world = "jungle" })
end)

test("track with no properties sends an empty map", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k" }
  togo.track("tap")
  same(h.callsNamed(fake, "track")[1].args[2], {})
end)

test("a value a native SDK cannot carry is dropped and reported to onError", function()
  local togo, fake = h.load(API)
  local seen = {}
  togo.init{ writeKey = "k", onError = function(e) seen[#seen + 1] = e end }
  togo.track("buy", { item = "sword", tags = { "a" }, fn = function() end, nan = 0 / 0, big = math.huge, [1] = "x" })
  eq(#seen, 0, "never inside the call")
  h.tick(fake)
  same(h.callsNamed(fake, "track")[1].args[2], { item = "sword" })
  local codes = {}
  for _, e in ipairs(seen) do codes[#codes + 1] = e.code .. ":" .. tostring(e.property) end
  table.sort(codes)
  same(codes, { "property_name_invalid:nil", "property_value_invalid:big", "property_value_invalid:fn",
    "property_value_invalid:nan", "property_value_invalid:tags" })
  for _, e in ipairs(seen) do eq(e.eventName, "buy", "eventName") end
end)

test("a name or value that is not valid UTF-8 is dropped and reported, the rest sent", function()
  local togo, fake = h.load(API)
  local seen = {}
  togo.init{ writeKey = "k", onError = function(e) seen[#seen + 1] = e end }
  -- "é" is two bytes: cut after the first, it ends mid-character.
  local cut = string.sub("\195\169t\195\169", 1, 1)
  togo.track("level", {
    [cut] = 1,
    name = "caf\195\169",           -- valid: kept
    emoji = "\240\159\153\130",     -- valid four-byte character: kept
    half = "ab" .. cut,             -- a value cut mid-character
    overlong = "\192\175",          -- an overlong "/"
    surrogate = "\237\160\128",     -- U+D800, a surrogate
    beyond = "\244\144\128\128",    -- past U+10FFFF
  })
  h.tick(fake)
  same(h.callsNamed(fake, "track")[1].args[2], { name = "caf\195\169", emoji = "\240\159\153\130" })
  local codes = {}
  for _, e in ipairs(seen) do codes[#codes + 1] = e.code .. ":" .. tostring(e.property) end
  table.sort(codes)
  same(codes, { "property_name_invalid:nil", "property_value_invalid:beyond", "property_value_invalid:half",
    "property_value_invalid:overlong", "property_value_invalid:surrogate" })
end)

test("an event name or user id that is not valid UTF-8 never reaches the bridge as one", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k" }
  togo.track("lev\195")
  eq(#h.callsNamed(fake, "track"), 0, "nothing sent")
  eq(h.linesMatching(fake, "valid UTF-8 text; nothing was sent"), 1)
  togo.identify("player-\195")
  eq(h.callsNamed(fake, "identify")[1].args[1], "", "sent empty, for the SDK to refuse")
end)

test("a person property name that cannot be used is reported with the person code", function()
  local togo, fake = h.load(API)
  local seen = {}
  togo.init{ writeKey = "k", onError = function(e) seen[#seen + 1] = e end }
  togo.setPersonProperties{ set = { [1] = "x", plan = {} }, setOnce = { [true] = 1 } }
  h.tick(fake)
  local codes = {}
  for _, e in ipairs(seen) do codes[#codes + 1] = e.code end
  table.sort(codes)
  same(codes, { "person_property_name_invalid", "person_property_name_invalid", "property_value_invalid" })
end)

test("a problem found in Lua is never reported while consent is denied", function()
  local togo, fake = h.load(API)
  local seen = {}
  togo.init{ writeKey = "k", consent = "denied", onError = function(e) seen[#seen + 1] = e end,
    defaultProperties = { bad = {} } }
  togo.track("e", { bad = {} })
  h.tick(fake)
  eq(#seen, 0, "denied, from init on")
  togo.setConsent("granted")
  togo.track("e", { bad = {} })
  h.tick(fake)
  eq(#seen, 1, "granted")
end)

test("a flush before init still calls its callback, once, after the call returns", function()
  local togo, fake = h.load(API)
  local calls = 0
  togo.flush(function() calls = calls + 1 end)
  eq(calls, 0, "never inside the call")
  eq(#h.callsNamed(fake, "flush"), 0, "nothing reaches the bridge")
  h.tick(fake)
  eq(calls, 1)
  h.tick(fake)
  eq(calls, 1, "once")
end)

test("a string option or unset name that is not valid UTF-8 never reaches the bridge", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k", appVersion = "1.\195", appBuild = "7" }
  eq(fake.options.appVersion, nil, "ignored")
  eq(fake.options.appBuild, "7", "the rest kept")
  eq(h.linesMatching(fake, "must be valid UTF-8 text"), 1)
  togo.setPersonProperties{ unset = { "plan", "ti\195", "\240\159\153\130" } }
  same(h.callsNamed(fake, "setPersonProperties")[1].args[1].unset, { "plan", "\240\159\153\130" })
end)

test("a name that is not a string sends nothing", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k" }
  togo.track(42)
  togo.track(nil, { a = 1 })
  eq(#h.callsNamed(fake, "track"), 0)
  eq(h.linesMatching(fake, "event name that is a string"), 2)
end)

test("properties that are not a table are not used, and the event is still sent", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k" }
  togo.track("a", "level=3")
  same(h.callsNamed(fake, "track")[1].args[2], {})
end)

test("identify passes a string id, and anything else as empty for the SDK to refuse", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k" }
  togo.identify("user-1")
  togo.identify(42)
  local calls = h.callsNamed(fake, "identify")
  eq(calls[1].args[1], "user-1")
  eq(calls[2].args[1], "")
end)

test("setPersonProperties carries typed fields, false to remove, and plain maps", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k" }
  togo.setPersonProperties{ email = "a@b.co", name = false, set = { plan = "pro", bad = {} },
    setOnce = { first = "2026" }, unset = { "old", 3, "older" } }
  local p = h.callsNamed(fake, "setPersonProperties")[1].args[1]
  eq(p.email, "a@b.co")
  eq(p.name, false)
  same(p.set, { plan = "pro" })
  same(p.setOnce, { first = "2026" })
  same(p.unset, { "old", "older" })
end)

test("setPersonProperties ignores a field of the wrong type", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k" }
  togo.setPersonProperties{ email = 5, unset = "old" }
  local p = h.callsNamed(fake, "setPersonProperties")[1].args[1]
  eq(p.email, nil)
  eq(p.unset, nil)
  togo.setPersonProperties("x")
  eq(#h.callsNamed(fake, "setPersonProperties"), 1)
end)

test("reset and the getters reach the bridge", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k" }
  togo.reset()
  eq(#h.callsNamed(fake, "reset"), 1)
  eq(togo.getAnonymousId(), "a-1")
  eq(togo.getDeviceId(), "d-1")
  eq(togo.getSessionId(), "s-1")
end)

test("the getters answer before init without reaching the bridge", function()
  local togo = h.load(API)
  eq(togo.getAnonymousId(), nil)
  eq(togo.getDeviceId(), nil)
  eq(togo.getSessionId(), nil)
  eq(togo.getConsent(), "notRequired")
end)

test("a flush callback runs once, when the bridge says it is done", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k" }
  local done = 0
  togo.flush(function() done = done + 1 end)
  local id = h.callsNamed(fake, "flush")[1].args[1]
  eq(done, 0, "not before the bridge says so")
  fake.dispatch({ kind = "flush", id = id })
  fake.dispatch({ kind = "flush", id = id })
  eq(done, 1)
end)

test("each flush has its own id, and one without a callback still flushes", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k" }
  togo.flush()
  togo.flush(function() end)
  local calls = h.callsNamed(fake, "flush")
  eq(#calls, 2)
  eq(calls[1].args[1] ~= calls[2].args[1], true)
end)

test("a native error reaches onError with its fields", function()
  local togo, fake = h.load(API)
  local seen
  togo.init{ writeKey = "k", onError = function(e) seen = e end }
  fake.dispatch({ kind = "error", code = "event_name_reserved", message = "m", eventIds = { "e1" }, eventName = "$x" })
  eq(seen.code, "event_name_reserved")
  eq(seen.message, "m")
  same(seen.eventIds, { "e1" })
  eq(seen.eventName, "$x")
end)

test("an onError or flush callback that raises is logged, never thrown into the bridge", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k", onError = function() error("boom") end }
  fake.dispatch({ kind = "error", code = "c", message = "m" })
  togo.flush(function() error("bang") end)
  fake.dispatch({ kind = "flush", id = h.callsNamed(fake, "flush")[1].args[1] })
  eq(h.linesMatching(fake, "onError raised an error"), 1)
  eq(h.linesMatching(fake, "flush callback raised an error"), 1)
end)

test("defaultProperties are cleaned like any map", function()
  local togo, fake = h.load(API)
  togo.init{ writeKey = "k", defaultProperties = { ok = 1, no = {} } }
  same(fake.options.defaultProperties, { ok = 1 })
end)

test("init passes the experiments to preload and the assignment endpoint", function()
  local togo, fake = h.load(API_PATH)
  togo.init{ writeKey = "togo_pkt_x", experiments = { "level_select", 7, "" }, assignEndpoint = "https://assign.example.test" }
  h.same(fake.options.experiments, { "level_select" }, "only names")
  eq(fake.options.assignEndpoint, "https://assign.example.test")
  eq(h.linesMatching(fake, "a list of experiment names"), 2, "each entry that is not a name is said")
end)

test("getExperiment asks the bridge and runs the listener with the answer, once", function()
  local togo, fake = h.load(API_PATH)
  togo.init{ writeKey = "togo_pkt_x" }
  local results = {}
  togo.getExperiment("level_select", function(result) results[#results + 1] = result end)
  local call = h.callsNamed(fake, "getExperiment")[1]
  eq(call.args[1], "level_select")
  fake.dispatch({ kind = "experiment", id = call.args[2], experiment = "level_select", status = "active", variant = "hard", participating = 1 })
  fake.dispatch({ kind = "experiment", id = call.args[2], experiment = "level_select", status = "active", variant = "hard", participating = 1 })
  eq(#results, 1, "once")
  h.same(results[1], { experiment = "level_select", status = "active", variant = "hard", participating = true })
end)

test("a non-participant's answer has no variant and participating false", function()
  local togo, fake = h.load(API_PATH)
  togo.init{ writeKey = "togo_pkt_x" }
  local got
  togo.getExperiment("level_select", function(result) got = result end)
  local id = h.callsNamed(fake, "getExperiment")[1].args[2]
  fake.dispatch({ kind = "experiment", id = id, experiment = "level_select", status = "active", participating = false })
  eq(got.variant, nil)
  eq(got.participating, false)
end)

test("each getExperiment has its own id, so two answers reach their own listeners", function()
  local togo, fake = h.load(API_PATH)
  togo.init{ writeKey = "togo_pkt_x" }
  local a, b
  togo.getExperiment("one", function(result) a = result.variant end)
  togo.getExperiment("two", function(result) b = result.variant end)
  local calls = h.callsNamed(fake, "getExperiment")
  fake.dispatch({ kind = "experiment", id = calls[2].args[2], experiment = "two", status = "active", variant = "y", participating = true })
  fake.dispatch({ kind = "experiment", id = calls[1].args[2], experiment = "one", status = "active", variant = "x", participating = true })
  eq(a, "x")
  eq(b, "y")
end)

test("getExperiment before init answers unavailable, after the call returns", function()
  local togo, fake = h.load(API_PATH)
  local got
  togo.getExperiment("level_select", function(result) got = result end)
  eq(got, nil, "never inside the call")
  h.tick(fake)
  h.same(got, { experiment = "level_select", status = "unavailable", participating = false })
  eq(#h.callsNamed(fake, "getExperiment"), 0)
end)

test("getExperiment with a name that is not text answers not_found, and without a listener asks nothing", function()
  local togo, fake = h.load(API_PATH)
  togo.init{ writeKey = "togo_pkt_x" }
  local got
  togo.getExperiment(42, function(result) got = result end)
  togo.getExperiment("level_select")
  h.tick(fake)
  eq(got.status, "not_found")
  eq(#h.callsNamed(fake, "getExperiment"), 0)
  eq(h.linesMatching(fake, "takes a function to call with the answer"), 1)
end)

test("a getExperiment listener that raises is logged, never thrown into the bridge", function()
  local togo, fake = h.load(API_PATH)
  togo.init{ writeKey = "togo_pkt_x" }
  togo.getExperiment("level_select", function() error("boom") end)
  local id = h.callsNamed(fake, "getExperiment")[1].args[2]
  fake.dispatch({ kind = "experiment", id = id, experiment = "level_select", status = "unavailable", participating = false })
  eq(h.linesMatching(fake, "getExperiment listener raised an error"), 1)
end)

test("cachedExperiment returns the stored answer as a table, or nil", function()
  local togo, fake = h.load(API_PATH)
  eq(togo.cachedExperiment("level_select"), nil, "before init")
  togo.init{ writeKey = "togo_pkt_x" }
  eq(togo.cachedExperiment("level_select"), nil, "nothing stored")
  fake.cached.level_select = { experiment = "level_select", status = "active", variant = "hard", participating = 1 }
  h.same(togo.cachedExperiment("level_select"), { experiment = "level_select", status = "active", variant = "hard", participating = true })
  eq(togo.cachedExperiment(false), nil, "a name that is not text")
end)
