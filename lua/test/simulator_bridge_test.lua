local h = require("harness")
local test, eq, same = h.test, h.eq, h.same

local function read(path)
  local file = assert(io.open(path))
  local text = file:read("*a")
  file:close()
  return text
end

-- The bridge's own JSON, cut out of the file, so these tests read what it writes
-- with the code that reads the edge's answers.
local json = (function()
  local source = read(BRIDGE_PATH)
  local from = assert(source:find("-- JSON: ", 1, true))
  local to = assert(source:find("-- Time, ids and text.", 1, true))
  local chunk = source:sub(from, to - 1) .. "\nreturn { encode = encode, decode = decode, NULL = NULL }"
  return assert(loadstring(chunk, "=json"))()
end)()

-- Epoch milliseconds of an ISO-8601 UTC time, for driving the fake clock.
local function epochMs(iso)
  local y, mo, d, hh, mi, ss, ms = iso:match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)%.(%d+)Z$")
  y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
  if mo <= 2 then y = y - 1 end
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local doy = math.floor((153 * (mo + (mo > 2 and -3 or 9)) + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  local days = era * 146097 + doe - 719468
  return ((days * 24 + tonumber(hh)) * 60 + tonumber(mi)) * 60000 + tonumber(ss) * 1000 + tonumber(ms)
end

-- The Simulator's plugin_togohq.lua, built here exactly as build-stub.sh builds
-- it, over a fake Solar2D: a clock, a timer, network.request, the Documents
-- directory (one file per `idFile`, kept across loads, so a second load is a
-- relaunch) and the skin's system.getInfo.
local function launch(opts)
  opts = opts or {}
  local sim = { ms = 0, frames = {}, requests = {}, errors = {}, listeners = {}, lines = {} }
  sim.idFile = opts.idFile or os.tmpname()
  local info = opts.info or { platform = "ios", model = "iPhone", manufacturer = "Apple" }
  system = {
    DocumentsDirectory = "documents",
    getTimer = function() return sim.ms end,
    getInfo = function(key) return info[key] end,
    pathForFile = function(name, base)
      assert(name == "togo-simulator.json" and base == "documents")
      return sim.idFile
    end,
  }
  timer = { performWithDelay = function(delay, fn) sim.frames[#sim.frames + 1] = fn end }
  network = {
    request = function(url, method, listener, params)
      sim.requests[#sim.requests + 1] = { url = url, method = method, listener = listener, params = params,
        body = json.decode(params.body) }
    end,
  }
  Runtime = { addEventListener = function(self, name, fn) sim.listeners[name] = fn end }
  local realTime, realPrint = os.time, print
  os.time = function() return 0 end
  print = function(line) sim.lines[#sim.lines + 1] = tostring(line) end
  local source = "local function api(...)\n" .. read(API_PATH) .. "\nend\n" .. read(BRIDGE_PATH)
  local ok, togo = pcall(assert(loadstring(source, "=plugin_togohq.lua")))
  os.time = realTime
  print = realPrint
  assert(ok, togo)
  -- Every call through the module records its print() lines, and never throws past here.
  sim.togo = setmetatable({}, { __index = function(_, k)
    if type(togo[k]) ~= "function" then return togo[k] end
    return function(...)
      local saved = print
      print = function(line) sim.lines[#sim.lines + 1] = tostring(line) end
      local results = { pcall(togo[k], ...) }
      print = saved
      assert(results[1], results[2])
      return unpack(results, 2)
    end
  end })
  -- The next frames: what the bridge deferred, until nothing more is.
  function sim.tick()
    local saved = print
    print = function(line) sim.lines[#sim.lines + 1] = tostring(line) end
    while #sim.frames > 0 do
      local pending = sim.frames
      sim.frames = {}
      for _, fn in ipairs(pending) do fn() end
    end
    print = saved
  end
  -- The edge's answer, as network.request delivers it, outside any module call.
  function sim.answer(i, status, body)
    local saved = print
    print = function(line) sim.lines[#sim.lines + 1] = tostring(line) end
    sim.requests[i].listener({ phase = "ended", status = status, response = body, isError = status == -1 })
    print = saved
  end
  function sim.respond(i, status, body)
    sim.answer(i, status, body)
    sim.tick()
  end
  function sim.said(text)
    local n = 0
    for _, line in ipairs(sim.lines) do
      if line:find(text, 1, true) then n = n + 1 end
    end
    return n
  end
  function sim.init(extra)
    local o = { writeKey = "togo_pkt_test", onError = function(e) sim.errors[#sim.errors + 1] = e end }
    for k, v in pairs(extra or {}) do o[k] = v end
    sim.togo.init(o)
  end
  return sim
end

local function names(body)
  local out = {}
  for i, e in ipairs(body.events) do out[i] = e.eventName end
  return out
end

test("bridge: a live key sends nothing and says once to use a test key; a test key sends", function()
  local sim = launch()
  sim.init{ writeKey = "togo_pkl_live" }
  sim.togo.track("level_complete", { level = 3 })
  sim.togo.identify("u1")
  local flushed = false
  sim.togo.flush(function() flushed = true end)
  sim.tick()
  eq(#sim.requests, 0, "nothing sent")
  eq(sim.said("sends events only with a test key"), 1, "said once")
  eq(sim.togo.getAnonymousId(), nil)
  eq(flushed, true, "a flush callback still runs")

  local live = launch()
  live.init()
  live.togo.track("level_complete")
  live.togo.flush()
  eq(#live.requests, 1, "a test key sends")
end)

test("bridge: a call that sends an event returns the id it is sent under; one that sends nothing returns nil", function()
  local sim = launch()
  sim.init()
  local returned = {
    sim.togo.track("level_complete"), sim.togo.identify("u1"), sim.togo.setPersonProperties{ set = { plan = "pro" } },
  }
  eq(sim.togo.track(""), nil)
  eq(sim.togo.identify("u1"), nil, "the same user again sends nothing")
  eq(sim.togo.setPersonProperties{}, nil)
  sim.togo.flush()
  local events = sim.requests[1].body.events
  eq(#events, 4)
  for i = 1, 3 do eq(events[i + 1].eventId, returned[i], "event " .. i) end
end)

test("bridge: track then flush posts one batch to /v1/events with the write key; the callback runs after the answer", function()
  local sim = launch()
  sim.ms = epochMs("2026-12-03T10:00:00.000Z")
  sim.init{ endpoint = "http://localhost:8787/", appVersion = "5.31" }
  sim.togo.track("level_complete", { level = 3, won = true, name = "forest" })
  local done = false
  sim.togo.flush(function() done = true end)
  eq(#sim.requests, 1)
  local r = sim.requests[1]
  eq(r.url, "http://localhost:8787/v1/events")
  eq(r.method, "POST")
  eq(r.params.headers["X-Write-Key"], "togo_pkt_test")
  eq(r.params.headers["Content-Type"], "application/json")
  sim.tick()
  eq(done, false, "not before the answer")
  sim.respond(1, 202, '{"accepted":2,"rejected":[]}')
  eq(done, true, "after the answer")
  local body = r.body
  eq(body.envelopeVersion, 2)
  eq(body.deviceIdMode, "simulator")
  eq(body.sessionIdMode, "sdk")
  same(body.device, { os = "iOS", model = "iPhone", manufacturer = "Apple" })
  same(body.app, { version = "5.31" })
  same(names(body), { "$session_started", "level_complete" })
  local e = body.events[2]
  same(e.properties, { level = 3, won = true, name = "forest" })
  eq(e.sdk.name, "sdk-solar2d")
  assert(type(e.sdk.version) == "string" and e.sdk.version:match("^%d+%.%d+%.%d+$"), "the plugin's semver")
  eq(e.clientEventTs, "2026-12-03T10:00:00.000Z")
  eq(e.sessionId, body.events[1].sessionId)
  assert(e.eventId:match("^%x+%-%x+%-4%x+%-[89ab]%x+%-%x+$"), "a UUID v4: " .. e.eventId)
  eq(#sim.errors, 0)
end)

test("bridge: an Android skin says Android", function()
  local sim = launch{ info = { platform = "android", model = "SM-N981x", manufacturer = "samsung" } }
  sim.init()
  sim.togo.track("a")
  sim.togo.flush()
  same(sim.requests[1].body.device, { os = "Android", model = "SM-N981x", manufacturer = "samsung" })
end)

-- A golden batch from sdks/scenarios, replayed through the bridge at the
-- golden's own times, with what a Simulator cannot match removed: the browser's
-- page and timezone, and which SDK, device and id store sent it.
local function project(body)
  local out = { envelopeVersion = body.envelopeVersion, clientSentTs = body.clientSentTs,
    sessionIdMode = body.sessionIdMode, events = {} }
  local seen, counts = {}, {}
  local function placeholder(kind, value)
    if value == nil then return nil end
    seen[kind] = seen[kind] or {}
    if not seen[kind][value] then
      counts[kind] = (counts[kind] or 0) + 1
      seen[kind][value] = "<" .. kind .. ":" .. counts[kind] .. ">"
    end
    return seen[kind][value]
  end
  for i, e in ipairs(body.events) do
    out.events[i] = {
      eventName = e.eventName, clientEventTs = e.clientEventTs, properties = e.properties,
      personProperties = e.personProperties, userId = e.userId,
      eventId = placeholder("eventId", e.eventId), anonymousId = placeholder("anonymousId", e.anonymousId),
      deviceId = placeholder("deviceId", e.deviceId), sessionId = placeholder("sessionId", e.sessionId),
    }
  end
  return out
end

for _, scenario in ipairs({ "signup_no_onboarding", "bounce" }) do
  test("bridge: replays the " .. scenario .. " golden batch as the browser SDK sent it", function()
    local golden = json.decode(read(SCENARIOS_PATH .. "/expected/" .. scenario .. ".json"))
    eq(#golden.batches, 1, "a golden with one batch")
    local expected = golden.batches[1].body
    local sim = launch()
    sim.init()
    for _, e in ipairs(expected.events) do
      sim.ms = epochMs(e.clientEventTs)
      if e.eventName == "$identify" then
        sim.togo.identify(e.userId)
      elseif e.eventName == "$set_person_properties" then
        local set = e.personProperties.set
        sim.togo.setPersonProperties{ email = set["$email"], name = set["$name"] }
      elseif e.eventName ~= "$session_started" then
        sim.togo.track(e.eventName, e.properties)
      end
    end
    sim.ms = epochMs(expected.clientSentTs)
    sim.togo.flush()
    eq(#sim.requests, 1)
    same(project(sim.requests[1].body), project(expected))
  end)
end

test("bridge: ids survive a relaunch; reset() changes the visitor and session, not the device; denied deletes the file", function()
  local first = launch()
  first.init()
  first.togo.identify("u1")
  local anonymous, deviceId = first.togo.getAnonymousId(), first.togo.getDeviceId()
  assert(anonymous and deviceId)

  local again = launch{ idFile = first.idFile }
  again.init()
  eq(again.togo.getAnonymousId(), anonymous, "anonymous id kept")
  eq(again.togo.getDeviceId(), deviceId, "device id kept")
  again.togo.track("a")
  local session = again.togo.getSessionId()
  again.togo.reset()
  again.togo.track("b")
  again.togo.flush()
  local events = again.requests[1].body.events
  same(names(again.requests[1].body), { "$session_started", "a", "$session_started", "b" })
  eq(events[2].userId, "u1", "the stored user")
  eq(events[4].userId, nil, "logged out")
  assert(events[4].anonymousId ~= anonymous, "a new visitor")
  eq(events[4].deviceId, deviceId, "the same device")
  assert(again.togo.getSessionId() ~= session, "a new session")

  again.togo.setConsent("denied")
  eq(io.open(again.idFile), nil, "the file is deleted")
  eq(again.togo.getAnonymousId(), nil)
end)

test("bridge: pending holds events, granted sends them in one session, denied drops them", function()
  local sim = launch()
  sim.init{ consent = "pending" }
  sim.togo.track("a")
  sim.togo.track("b")
  sim.togo.flush()
  eq(#sim.requests, 0, "nothing while pending")
  eq(sim.togo.getAnonymousId(), nil, "no id minted while pending")
  eq(io.open(sim.idFile):read("*a"), "", "nothing stored while pending")
  sim.togo.setConsent("granted")
  sim.togo.flush()
  same(names(sim.requests[1].body), { "$session_started", "a", "b" })

  local denied = launch()
  denied.init{ consent = "pending" }
  local held = denied.togo.track("a")
  eq(type(held), "string", "a pending event returns the id it is held under")
  denied.togo.setConsent("denied")
  -- No id while denied, as on a device: the native SDKs follow the same rule.
  eq(denied.togo.track("b"), nil, "track returns no id while denied")
  eq(denied.togo.identify("user_1"), nil, "identify returns no id while denied")
  eq(denied.togo.setPersonProperties{ set = { plan = "pro" } }, nil, "setPersonProperties returns no id while denied")
  denied.togo.setConsent("granted")
  local sent = denied.togo.track("c")
  denied.togo.flush()
  same(names(denied.requests[1].body), { "$session_started", "c" })
  eq(denied.requests[1].body.events[2].eventId, sent, "sent under the id its call returned")
end)

test("bridge: a rejected[] entry reaches onError with its code, after the call returned", function()
  local sim = launch()
  sim.init()
  sim.togo.track("a")
  sim.togo.flush()
  local id = sim.requests[1].body.events[2].eventId
  sim.answer(1, 202, '{"accepted":1,"rejected":[{"eventId":"' .. id .. '","reason":"timestamp_too_old"}]}')
  eq(#sim.errors, 0, "never inside the network callback")
  sim.tick()
  eq(#sim.errors, 1)
  eq(sim.errors[1].code, "timestamp_too_old")
  eq(sim.errors[1].eventName, "a")
  same(sim.errors[1].eventIds, { id })
end)

test("bridge: a failed upload keeps the queue for the next flush and never throws into the game", function()
  local sim = launch()
  sim.init()
  sim.togo.track("a")
  sim.togo.flush()
  sim.respond(1, -1, "The Internet connection appears to be offline.")
  sim.togo.flush()
  eq(#sim.requests, 2, "sent again")
  eq(sim.requests[2].body.events[2].eventId, sim.requests[1].body.events[2].eventId, "the same event")
  sim.respond(2, 503, "")
  sim.togo.flush()
  eq(#sim.requests, 3, "a 5xx is kept too")
  sim.respond(3, 202, "not json")
  sim.togo.flush()
  eq(#sim.requests, 3, "delivered, so nothing left")
  eq(#sim.errors, 0)
end)

test("bridge: a 401 stops sending and says the key was rejected", function()
  local sim = launch()
  sim.init()
  sim.togo.track("a")
  sim.togo.flush()
  sim.respond(1, 401, "")
  sim.togo.track("b")
  sim.togo.flush()
  eq(#sim.requests, 1)
  eq(sim.errors[1].code, "write_key_rejected")
end)

test("bridge: identity, person properties and the checks a native SDK makes", function()
  local sim = launch()
  sim.init{ defaultProperties = { build = "dev" } }
  sim.togo.identify("")
  sim.togo.identify("u1")
  sim.togo.identify("u1")
  sim.togo.setPersonProperties{ email = false, name = "Ana", set = { plan = "pro" }, unset = { "old" } }
  sim.togo.setPersonProperties{}
  sim.togo.track("$identify")
  sim.togo.track("$custom", { ["$os"] = "x" })
  sim.togo.track("")
  sim.togo.flush()
  sim.tick()
  local body = sim.requests[1].body
  same(names(body), { "$session_started", "$identify", "$set_person_properties", "$custom" })
  same(body.events[2].properties, {}, "no default properties on $identify")
  local ops = body.events[3].personProperties
  eq(ops.set["$email"], json.NULL, "false removes it")
  eq(ops.set["$name"], "Ana")
  eq(ops.set.plan, "pro")
  same(ops.unset, { "old" })
  same(body.events[4].properties, { ["$os"] = "x", build = "dev" }, "sent for verify_tracking")
  local codes = {}
  for i, e in ipairs(sim.errors) do codes[i] = e.code end
  same(codes, { "user_id_invalid", "event_name_reserved", "property_reserved", "event_name_empty" })
  eq(sim.errors[3].eventName, "$custom", "the event a reserved property was sent on")
  eq(sim.errors[3].property, "$os")
end)

test("bridge: getExperiment answers unavailable after the call returns; cachedExperiment is nil", function()
  local sim = launch()
  sim.init()
  local got
  sim.togo.getExperiment("level_select", function(result) got = result end)
  eq(got, nil, "never inside the call")
  sim.tick()
  eq(got.status, "unavailable")
  eq(got.variant, nil)
  eq(sim.togo.cachedExperiment("level_select"), nil)
end)

test("bridge: sessions off (sessionTimeoutSeconds 0) send no session id and no $session_started", function()
  local sim = launch()
  sim.init{ sessionTimeoutSeconds = 0 }
  sim.togo.track("a")
  sim.togo.flush()
  local body = sim.requests[1].body
  eq(body.sessionIdMode, "disabled")
  same(names(body), { "a" })
  eq(body.events[1].sessionId, nil)
end)

test("bridge: the app going to the background flushes", function()
  local sim = launch()
  sim.init()
  sim.togo.track("a")
  sim.listeners.system({ type = "applicationSuspend" })
  eq(#sim.requests, 1)
end)

test("bridge: defines every function togohq.lua calls on its bridge", function()
  local bridge = assert(loadstring("local function api(n) return n end\n" .. read(BRIDGE_PATH)))
  system = { getTimer = function() return 0 end }
  local native = bridge()
  local called = 0
  for name in read(API_PATH):gmatch("native%.([%a_][%w_]*)%s*%(") do
    called = called + 1
    eq(type(native[name]), "function", "native." .. name)
  end
  assert(called >= 13, "found the calls: " .. called)
end)

test("bridge: leaves the game's math.random alone, and a game's fixed seed does not fix its ids", function()
  math.randomseed(42)
  local expected = { math.random(1000), math.random(1000), math.random(1000) }
  math.randomseed(42)
  local first = launch()
  first.init()
  first.togo.track("a")
  eq(math.random(1000), expected[1], "the game's sequence, untouched by loading and tracking")
  first.togo.flush()
  math.randomseed(42)
  local second = launch()
  second.init()
  second.togo.track("a")
  second.togo.flush()
  assert(first.requests[1].body.events[2].eventId ~= second.requests[1].body.events[2].eventId,
    "two runs after the same math.randomseed mint different ids")
  eq(math.random(1000), expected[1], "still the game's sequence")
end)

test("bridge: a flush callback waits for every queued event, even when an upload is already out", function()
  local sim = launch()
  sim.init()
  for i = 1, 60 do sim.togo.track("e" .. i) end
  -- 50 queued at once sent the first batch; the rest wait.
  eq(#sim.requests, 1, "the full batch went at once")
  local done = false
  sim.togo.flush(function() done = true end)
  sim.tick()
  eq(done, false, "not while the first batch is out")
  sim.respond(1, 202, '{"accepted":50,"rejected":[]}')
  eq(#sim.requests, 2, "the rest go straight after")
  eq(done, false, "not before the rest are answered")
  sim.respond(2, 202, '{"accepted":11,"rejected":[]}')
  eq(done, true, "once nothing is left")

  local offline = launch()
  offline.init()
  offline.togo.track("a")
  local ran = false
  offline.togo.flush(function() ran = true end)
  offline.respond(1, -1, "offline")
  eq(ran, true, "a failed upload ends the attempt; the events stay queued")
end)

test("bridge: identify() while pending, for a user the file does not hold, is a new visitor at the grant", function()
  local first = launch()
  first.init()
  first.togo.identify("alice")
  local alice = first.togo.getAnonymousId()

  local again = launch{ idFile = first.idFile }
  again.init{ consent = "pending" }
  again.togo.identify("bob")
  again.togo.setConsent("granted")
  again.togo.flush()
  local events = again.requests[1].body.events
  eq(events[2].eventName, "$identify")
  eq(events[2].userId, "bob")
  assert(events[2].anonymousId ~= alice, "bob does not inherit alice's anonymous id")

  local same = launch{ idFile = first.idFile }
  same.init{ consent = "pending" }
  same.togo.identify("bob")
  same.togo.setConsent("granted")
  eq(same.togo.getAnonymousId(), again.togo.getAnonymousId(), "the same user keeps the visitor")
end)

test("bridge: a name check reports nothing while consent is denied, and still reports after a grant", function()
  local sim = launch()
  sim.init{ consent = "denied" }
  sim.togo.track("a", { ["$x"] = 1 })
  sim.togo.setPersonProperties{ set = { ["$y"] = 1 } }
  sim.tick()
  eq(#sim.errors, 0, "nothing while denied")
  sim.togo.setConsent("granted")
  sim.togo.track("a", { ["$x"] = 1 })
  sim.tick()
  eq(#sim.errors, 1)
  eq(sim.errors[1].code, "property_reserved")
end)


test("bridge: the email check answers the shared cases", function()
  local cases = json.decode(read(SCENARIOS_PATH .. "/fixtures/email-cases.json"))
  for key, reported in pairs({ emails = 1, notEmails = 0 }) do
    assert(#cases[key] > 0, key)
    for _, text in ipairs(cases[key]) do
      local sim = launch()
      sim.init()
      sim.togo.track("a", { [text] = 1 })
      sim.tick()
      eq(#sim.errors, reported, text)
      if reported == 1 then
        eq(sim.errors[1].code, "property_name_invalid", text)
        assert(sim.errors[1].property:find("<email>", 1, true), text)
      end
    end
  end
end)

test("bridge: a reported name holds none of the address", function()
  local sim = launch()
  sim.init()
  sim.togo.track("a", { ["logo@2x.png for ada@customer.com now"] = 1 })
  sim.tick()
  eq(sim.errors[1].property, "logo@2x.png for <email> now")
end)
