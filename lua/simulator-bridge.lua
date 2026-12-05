-- The native bridge for the Solar2D Simulator, where a native plugin does not
-- load. With a test key (togo_pkt_...) it sends real test events from Lua, so a
-- game's tracking can be checked in the Simulator with no phone; with any other
-- key every call does nothing and the first says so once, because nothing from
-- a developer's laptop belongs in a project's charts. build-stub.sh appends this
-- to togohq.lua, wrapped as `api`, to make the Simulator's plugin_togohq.lua; a
-- game's code runs unchanged there and on a device.
--
-- It does what the iOS and Android SDKs do for a short, online test run: the
-- same envelope, ids kept in a file, sessions and their $session_started, the
-- same $identify and $set_person_properties, consent, and the edge's per-event
-- refusals handed to onError. What it leaves out on purpose: a queue on disk,
-- retry with backoff, the app lifecycle events and experiments (which answer
-- unavailable). It is Lua 5.1 and requires no module, so it carries its own
-- small JSON.

local TEST_KEY_PREFIX = "togo_pkt_"
local DEFAULT_ENDPOINT = "https://in.togohq.ai"
local ENVELOPE_VERSION = 2
-- Wire format: the batch says where its device id came from.
local DEVICE_ID_MODE = "simulator"
local BATCH_SIZE = 50
local FLUSH_INTERVAL_MS = 5000
local MAX_RETRIES = 5
local DEFAULT_SESSION_TIMEOUT_S = 1800
local SESSION_HARD_CAP_MS = 86400000 -- 24 hours, never configurable
local MAX_EVENT_NAME_LENGTH = 255
local MAX_USER_ID_LENGTH = 128
local MAX_NAME_LENGTH = 255
local SHOWN_LENGTH = 64
local ID_FILE = "togo-simulator.json"
-- Names the SDK sends itself; a game's event may not use one.
local RESERVED_EVENTS = {
  ["$set_person_properties"] = true, ["$identify"] = true, ["$session_started"] = true,
  ["$experiment_entered"] = true, ["$app_installed"] = true, ["$app_updated"] = true,
  ["$app_opened"] = true, ["$page_viewed"] = true, ["$page_left"] = true,
}

local function log(message)
  print("[togo] " .. message)
end

-- Run `fn` after the current call has returned, at the next frame.
local function later(fn)
  local t = rawget(_G, "timer")
  if type(t) == "table" and type(t.performWithDelay) == "function" then
    t.performWithDelay(1, fn)
  else
    fn()
  end
end

---------------------------------------------------------------------------
-- JSON: encode what the envelope holds, decode what the edge answers.

local NULL = setmetatable({}, { __tostring = function() return "null" end })
local ARRAY = {}
local function array(t)
  return setmetatable(t or {}, ARRAY)
end

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
local function encodeString(s)
  return '"' .. s:gsub('[%c"\\]', function(c)
    return ESCAPES[c] or string.format("\\u%04x", string.byte(c))
  end) .. '"'
end

local encode
function encode(value)
  local kind = type(value)
  if value == NULL or value == nil then return "null" end
  if kind == "boolean" then return value and "true" or "false" end
  if kind == "number" then
    if value == math.floor(value) and math.abs(value) < 1e15 then return string.format("%.0f", value) end
    return string.format("%.17g", value)
  end
  if kind == "string" then return encodeString(value) end
  local parts = {}
  if getmetatable(value) == ARRAY then
    for _, item in ipairs(value) do parts[#parts + 1] = encode(item) end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  local keys = {}
  for key in pairs(value) do keys[#keys + 1] = key end
  table.sort(keys)
  for _, key in ipairs(keys) do parts[#parts + 1] = encodeString(key) .. ":" .. encode(value[key]) end
  return "{" .. table.concat(parts, ",") .. "}"
end

-- A small, strict decoder: nil when the text is not JSON.
local function decode(text)
  local pos = 1
  local function skip() pos = text:find("[^ \t\r\n]", pos) or #text + 1 end
  local parseValue
  local function parseString()
    local out, i = {}, pos + 1
    while true do
      local c = text:sub(i, i)
      if c == "" then error("unterminated string") end
      if c == '"' then pos = i + 1; return table.concat(out) end
      if c == "\\" then
        local e = text:sub(i + 1, i + 1)
        local simple = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
        if simple[e] then
          out[#out + 1] = simple[e]; i = i + 2
        elseif e == "u" then
          local code = tonumber(text:sub(i + 2, i + 5), 16) or error("bad escape")
          i = i + 6
          if code >= 0xD800 and code <= 0xDBFF and text:sub(i, i + 1) == "\\u" then
            local low = tonumber(text:sub(i + 2, i + 5), 16) or error("bad escape")
            code = 0x10000 + (code - 0xD800) * 0x400 + (low - 0xDC00)
            i = i + 6
          end
          if code < 0x80 then out[#out + 1] = string.char(code)
          elseif code < 0x800 then out[#out + 1] = string.char(0xC0 + math.floor(code / 64), 0x80 + code % 64)
          elseif code < 0x10000 then
            out[#out + 1] = string.char(0xE0 + math.floor(code / 4096), 0x80 + math.floor(code / 64) % 64, 0x80 + code % 64)
          else
            out[#out + 1] = string.char(0xF0 + math.floor(code / 262144), 0x80 + math.floor(code / 4096) % 64,
              0x80 + math.floor(code / 64) % 64, 0x80 + code % 64)
          end
        else
          error("bad escape")
        end
      else
        out[#out + 1] = c; i = i + 1
      end
    end
  end
  function parseValue()
    skip()
    local c = text:sub(pos, pos)
    if c == "{" then
      local out = {}
      pos = pos + 1; skip()
      if text:sub(pos, pos) == "}" then pos = pos + 1; return out end
      while true do
        skip()
        if text:sub(pos, pos) ~= '"' then error("expected a key") end
        local key = parseString()
        skip()
        if text:sub(pos, pos) ~= ":" then error("expected :") end
        pos = pos + 1
        out[key] = parseValue()
        skip()
        local d = text:sub(pos, pos); pos = pos + 1
        if d == "}" then return out end
        if d ~= "," then error("expected , or }") end
      end
    elseif c == "[" then
      local out = array()
      pos = pos + 1; skip()
      if text:sub(pos, pos) == "]" then pos = pos + 1; return out end
      while true do
        out[#out + 1] = parseValue()
        skip()
        local d = text:sub(pos, pos); pos = pos + 1
        if d == "]" then return out end
        if d ~= "," then error("expected , or ]") end
      end
    elseif c == '"' then
      return parseString()
    else
      for word, value in pairs({ ["true"] = true, ["false"] = false, ["null"] = NULL }) do
        if text:sub(pos, pos + #word - 1) == word then pos = pos + #word; return value end
      end
      local number = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
      if not number or number == "" then error("unexpected " .. c) end
      pos = pos + #number
      return tonumber(number)
    end
  end
  local ok, result = pcall(function()
    local value = parseValue()
    skip()
    if pos <= #text then error("trailing text") end
    return value
  end)
  if ok then return result end
  return nil
end

---------------------------------------------------------------------------
-- Time, ids and text.

local wallAtLoad = os.time() * 1000
local timerAtLoad = system.getTimer()
-- Wall-clock milliseconds: os.time() has whole seconds, Solar2D's timer has the rest.
local function nowMs()
  return wallAtLoad + math.floor(system.getTimer() - timerAtLoad)
end

local function iso(ms)
  return os.date("!%Y-%m-%dT%H:%M:%S", math.floor(ms / 1000)) .. string.format(".%03dZ", ms % 1000)
end

-- The bridge's own generator, never the game's math.random: reseeding that
-- would change a seeded game's play in the Simulator, and a game that seeds it
-- with a constant would make every run mint the same ids. A 32-bit LCG, exact in
-- a double (the product stays under 2^53), seeded from the clocks and a table's
-- address, which differs per run.
local state = (os.time() + math.floor(os.clock() * 1000000)
  + (tonumber(tostring({}):match("0x(%x+)") or "0", 16) or 0)) % 4294967296
local function nextNibble()
  state = (1664525 * state + 1013904223) % 4294967296
  return math.floor(state / 268435456) -- the top 4 bits, the LCG's best
end
-- A random UUID v4, as the edge requires of an eventId.
local function randomId()
  return (string.gsub("xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx", "[xy]", function(c)
    local v = nextNibble()
    if c == "y" then v = 8 + v % 4 end
    return string.format("%x", v)
  end))
end

-- Length in UTF-16 code units, the unit every limit is counted in.
local function utf16Length(s)
  local n = 0
  for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    n = n + ((string.byte(ch) >= 0xF0) and 2 or 1)
  end
  return n
end

local function hasControl(s)
  return s:find("%c") ~= nil or s:find("\194[\128-\159]") ~= nil
end

local EMAIL = "[^%s@<>()%[%]\",;:]+@()[^%s@<>()%[%]\",;:]+%.%a%a+"
-- What follows an "@" in a file's name: `button@2x.png` is a file, not an address.
local FILE_NAME = "^[^%s@<>()%[%]\",;:.]+%.(%w+)()"
local FILE_EXTENSIONS = {}
for extension in ("png jpg jpeg gif webp svg mp3 mp4 wav ogg ttf otf json xml txt html css js lua pdf"):gmatch("%w+") do
  FILE_EXTENSIONS[extension] = true
end

-- The first email address in `s` at or after `from`: where it starts and ends.
-- Held to fixtures/email-cases.json in the shared scenarios, as every SDK's own check is.
local function findEmail(s, from)
  while true do
    local first, last, domain = s:find(EMAIL, from)
    if not first then return nil end
    local extension, after = s:match(FILE_NAME, domain)
    if not (extension and FILE_EXTENSIONS[extension:lower()]) or s:find("^%-", after) or s:find("^%.%w", after) then
      return first, last
    end
    from = domain
  end
end

local function shown(name)
  local cut, n = {}, 0
  for ch in name:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    n = n + ((string.byte(ch) >= 0xF0) and 2 or 1)
    if n > SHOWN_LENGTH then break end
    cut[#cut + 1] = ch
  end
  local text, from, out = table.concat(cut), 1, {}
  while true do
    local first, last = findEmail(text, from)
    if not first then break end
    out[#out + 1] = text:sub(from, first - 1) .. "<email>"
    from = last + 1
  end
  return table.concat(out) .. text:sub(from)
end

---------------------------------------------------------------------------
-- State.

local dispatcher = nil
local options = {}
local testKey = false
local warned = false
local disabled = false
local consent = "not_required"
local ids = nil -- { anonymousId, deviceId, userId }, read or minted at the first permitted moment
local userId = nil
-- reset() before the file could be read: the stored visitor is not this one.
local loggedOutBeforeLoad = false
local session = nil -- { id, startedAt, lastActivityAt }
local sessionTimeoutMs = DEFAULT_SESSION_TIMEOUT_S * 1000
local queue = {}
local held = {}
local inFlight = false
local scheduled = false
local attempts = 0
local reportedNames = {}
local app, device = nil, nil

local function permitted()
  return consent == "not_required" or consent == "granted"
end

local function report(code, message, eventIds, eventName, property)
  log(message)
  if not dispatcher then return end
  later(function()
    dispatcher({ kind = "error", code = code, message = message, eventIds = eventIds or {}, eventName = eventName, property = property })
  end)
end

local function idPath()
  return system.pathForFile(ID_FILE, system.DocumentsDirectory)
end

local function save()
  local path = idPath()
  local file = path and io.open(path, "w")
  if not file then return end
  file:write(encode({ anonymousId = ids.anonymousId, deviceId = ids.deviceId, userId = userId }))
  file:close()
end

-- The ids, read from the file or minted: only while consent permits storing them.
local function identity()
  if ids then return ids end
  if not permitted() then return nil end
  local stored = nil
  local path = idPath()
  local file = path and io.open(path, "r")
  if file then
    stored = decode(file:read("*a") or "")
    file:close()
  end
  if type(stored) ~= "table" then stored = {} end
  if loggedOutBeforeLoad then
    stored.anonymousId, stored.userId = nil, nil
    loggedOutBeforeLoad = false
  end
  ids = {
    anonymousId = type(stored.anonymousId) == "string" and stored.anonymousId or randomId(),
    deviceId = type(stored.deviceId) == "string" and stored.deviceId or randomId(),
  }
  -- A user identified before the file was read wins over the stored one, and
  -- if it is not the stored one, that was a missed logout: a new visitor, or
  -- the stored anonymous id would link the two people.
  if userId == nil then
    if type(stored.userId) == "string" then userId = stored.userId end
  elseif type(stored.userId) == "string" and stored.userId ~= userId then
    ids.anonymousId = randomId()
  end
  save()
  return ids
end

local function sessionOver(s, at)
  return at - s.startedAt > SESSION_HARD_CAP_MS or at - s.lastActivityAt > sessionTimeoutMs
end

---------------------------------------------------------------------------
-- The queue and the upload.

local flush

local function schedule(delayMs)
  if scheduled then return end
  scheduled = true
  timer.performWithDelay(delayMs, function()
    scheduled = false
    flush()
  end)
end

local function event(name, at, eventId, user, sessionId, properties, personProperties)
  local e = {
    eventName = name,
    clientEventTs = iso(at),
    eventId = eventId,
    anonymousId = ids.anonymousId,
    deviceId = ids.deviceId,
    userId = user,
    sessionId = sessionId,
    properties = properties or {},
    personProperties = personProperties,
    sdk = { name = options.sdkName, version = options.sdkVersion },
  }
  return e
end

local function enqueue(e)
  queue[#queue + 1] = e
  if #queue >= BATCH_SIZE and not inFlight then
    flush()
  else
    schedule(FLUSH_INTERVAL_MS)
  end
end

-- The session the event at `at` belongs to, opening one — and its
-- $session_started, just before the event — when there is none.
local function touchSession(at, user)
  if sessionTimeoutMs <= 0 then return nil end
  if session and not sessionOver(session, at) then
    session.lastActivityAt = at
    return session.id
  end
  session = { id = randomId(), startedAt = at, lastActivityAt = at }
  enqueue(event("$session_started", at, randomId(), user, session.id, {}))
  return session.id
end

-- One call's event, stamped with the ids and session now, or held while consent is pending.
-- Returns its id, or nil when it is not sent.
local function submit(name, properties, personProperties)
  if disabled or not testKey then return end
  local pending = { name = name, at = nowMs(), eventId = randomId(), userId = userId, properties = properties, personProperties = personProperties }
  if consent == "pending" then
    held[#held + 1] = pending
    if #held > (options.consentBufferMaxEvents or 100) then
      local evicted = table.remove(held, 1)
      report("queue_full", '"' .. evicted.name .. '" dropped: over consentBufferMaxEvents awaiting consent',
        { evicted.eventId }, evicted.name)
    end
    return pending.eventId
  end
  if not permitted() or not identity() then return end
  local sessionId = touchSession(pending.at, pending.userId)
  enqueue(event(name, pending.at, pending.eventId, pending.userId, sessionId, properties, personProperties))
  return pending.eventId
end

-- What pending held, under the ids minted now, in one session.
local function releaseHeld()
  if #held == 0 or not identity() then return end
  local events = held
  held = {}
  for _, p in ipairs(events) do
    local sessionId = touchSession(p.at, p.userId)
    enqueue(event(p.name, p.at, p.eventId, p.userId, sessionId, p.properties, p.personProperties))
  end
end

local function batchBody(events)
  local body = {
    envelopeVersion = ENVELOPE_VERSION,
    clientSentTs = iso(nowMs()),
    deviceIdMode = DEVICE_ID_MODE,
    sessionIdMode = sessionTimeoutMs <= 0 and "disabled" or "sdk",
    app = app,
    device = device,
    events = array(events),
  }
  for _, e in ipairs(events) do
    if e.personProperties and e.personProperties.unset then setmetatable(e.personProperties.unset, ARRAY) end
  end
  return encode(body)
end

-- The flush callbacks waiting for the queue to drain. Each runs once nothing
-- queued before it is left to send, or once an upload has failed and kept the
-- rest: a game that exits in its callback has sent what it tracked.
local waiting = {}
local function finished()
  if not dispatcher then waiting = {} return end
  local ids = waiting
  waiting = {}
  for _, id in ipairs(ids) do
    later(function() dispatcher({ kind = "flush", id = id }) end)
  end
end

local function handle(response, events)
  inFlight = false
  local status = response.status
  local function keep()
    for i = #events, 1, -1 do table.insert(queue, 1, events[i]) end
    attempts = attempts + 1
    if attempts <= MAX_RETRIES then schedule(FLUSH_INTERVAL_MS) end
    finished()
  end
  if response.isError or status == nil or status < 0 then
    log("an upload to " .. options.endpoint .. " failed (" .. tostring(response.response or "no connection")
      .. "); " .. #events .. " event(s) are kept for the next flush.")
    keep()
  elseif status == 429 or status >= 500 or (status < 400 and status ~= 202) then
    log("the ingest endpoint answered " .. status .. "; " .. #events .. " event(s) are kept for the next flush.")
    keep()
  else
    attempts = 0
    local eventIds = {}
    for i, e in ipairs(events) do eventIds[i] = e.eventId end
    if status == 401 then
      disabled = true
      queue = {}
      report("write_key_rejected", "the write key was rejected (401). No more events will be sent until the "
        .. "Simulator restarts. Check the key.", eventIds)
    elseif status == 413 then
      report("batch_too_large", "the ingest endpoint refused a batch as too large (413); " .. #events
        .. " event(s) dropped. Usually one very large property value: check what you pass to track().", eventIds)
    elseif status >= 400 then
      report("batch_rejected", "a batch was rejected (" .. status .. "); " .. #events
        .. " event(s) dropped. A bug in sdk-solar2d's Simulator bridge, not in your code.", eventIds)
    else
      local answer = decode(response.response or "")
      local rejected = type(answer) == "table" and answer.rejected
      if type(rejected) == "table" then
        for _, item in ipairs(rejected) do
          if type(item) == "table" and type(item.eventId) == "string" and type(item.reason) == "string" then
            local name = nil
            for _, e in ipairs(events) do
              if e.eventId == item.eventId then name = e.eventName end
            end
            report(item.reason, '"' .. (name or "?") .. '" was rejected (' .. item.reason .. "): "
              .. "https://togohq.ai/docs/reference/event-diagnostics#" .. item.reason, { item.eventId }, name)
          end
        end
      end
    end
    if #queue == 0 then
      finished()
    elseif #waiting > 0 and not disabled then
      flush()
    else
      schedule(0)
    end
  end
end

function flush(flushId)
  if flushId then waiting[#waiting + 1] = flushId end
  -- In flight: that upload's answer sends the rest, then runs the callbacks.
  if inFlight then return end
  if disabled or not testKey or not permitted() or #queue == 0 then
    finished()
    return
  end
  local events = {}
  while #events < BATCH_SIZE and #queue > 0 do events[#events + 1] = table.remove(queue, 1) end
  inFlight = true
  network.request(options.endpoint .. "/v1/events", "POST", function(response)
    if response.phase and response.phase ~= "ended" then return end
    handle(response, events)
  end, {
    headers = { ["Content-Type"] = "application/json", ["X-Write-Key"] = options.writeKey },
    body = batchBody(events),
  })
end

---------------------------------------------------------------------------
-- Checks a native SDK makes before sending, as it makes them under a test key:
-- reported once per name, and sent unchanged for verify_tracking to report.

local function checkNames(map, person, isList, eventName)
  if map == nil then return nil end
  for key, value in pairs(map) do
    local name = isList and value or key
    local reserved = name:sub(1, 1) == "$"
    local length = utf16Length(name)
    if reserved or length == 0 or length > MAX_NAME_LENGTH or hasControl(name) or findEmail(name, 1) then
      local code = reserved and (person and "person_property_reserved" or "property_reserved")
        or (person and "person_property_name_invalid" or "property_name_invalid")
      -- Never while consent is denied: that event is not sent, and is not one the
      -- game expected to be recorded. Not marked either, so the first one sent
      -- after a grant is still reported.
      if consent ~= "denied" and not reportedNames[code .. name] then
        reportedNames[code .. name] = true
        local why = reserved and 'names starting with "$" are reserved for Togo'
          or ("a property name is 1 to " .. MAX_NAME_LENGTH .. " characters, with no control character or email address")
        report(code, '"' .. shown(name) .. '" is sent for verify_tracking to report: ' .. why .. " (" .. code .. ").",
          {}, eventName, shown(name))
      end
    end
  end
  return map
end

---------------------------------------------------------------------------
-- The bridge.

local function simulator()
  if warned then return end
  warned = true
  log("in the Solar2D Simulator plugin.togohq sends events only with a test key (togo_pkt_...); "
    .. "with this key every call does nothing. A device build sends with any key.")
end

local function platformDevice()
  local getInfo = system.getInfo
  local osName = ({ ios = "iOS", android = "Android" })[getInfo("platform")]
  local d = {}
  if osName then d.os = osName end
  local model, manufacturer = getInfo("model"), getInfo("manufacturer")
  if type(model) == "string" and model ~= "" then d.model = model:sub(1, 64) end
  if type(manufacturer) == "string" and manufacturer ~= "" then d.manufacturer = manufacturer:sub(1, 64) end
  return next(d) and d or nil
end

local native = {
  setup = function(setupOptions, dispatch)
    dispatcher = dispatch
    options = setupOptions
    consent = setupOptions.consent or "not_required"
    testKey = type(setupOptions.writeKey) == "string" and setupOptions.writeKey:sub(1, #TEST_KEY_PREFIX) == TEST_KEY_PREFIX
    if not testKey then
      simulator()
      return
    end
    options.endpoint = (setupOptions.endpoint or DEFAULT_ENDPOINT):gsub("/+$", "")
    local timeout = setupOptions.sessionTimeoutSeconds or DEFAULT_SESSION_TIMEOUT_S
    sessionTimeoutMs = timeout <= 0 and 0 or math.min(timeout * 1000, SESSION_HARD_CAP_MS)
    if setupOptions.appVersion or setupOptions.appBuild then
      app = { version = setupOptions.appVersion, build = setupOptions.appBuild }
    end
    device = platformDevice()
    local runtime = rawget(_G, "Runtime")
    if type(runtime) == "table" and runtime.addEventListener then
      runtime:addEventListener("system", function(e)
        if e.type == "applicationSuspend" or e.type == "applicationExit" then flush() end
      end)
    end
    log("Solar2D Simulator: test events go to " .. options.endpoint .. "; check them with verify_tracking "
      .. "or the test inspector.")
  end,

  track = function(name, properties)
    if not testKey then return simulator() end
    local length = utf16Length(name)
    if length == 0 or length > MAX_EVENT_NAME_LENGTH then
      local code = length == 0 and "event_name_empty" or "event_name_too_long"
      report(code, "an event was not sent: its name must be 1 to " .. MAX_EVENT_NAME_LENGTH
        .. " characters (got " .. length .. ").", {}, length > 0 and name or nil)
      return
    end
    if name:sub(1, 1) == "$" then
      local message = '"' .. name .. '" %s: "$" names are reserved for Togo (event_name_reserved). If another '
        .. "tool forwards its events to Togo, stop it; otherwise rename the event without the \"$\"."
      if RESERVED_EVENTS[name] then
        report("event_name_reserved", message:format("was not sent"), {}, name)
        return
      end
      log(message:format("is sent for verify_tracking to report, and refused"))
    end
    local merged = {}
    for key, value in pairs(options.defaultProperties or {}) do merged[key] = value end
    for key, value in pairs(properties or {}) do merged[key] = value end
    return submit(name, checkNames(merged, false, false, name))
  end,

  identify = function(id)
    if not testKey then return simulator() end
    local length = utf16Length(id)
    if length == 0 or length > MAX_USER_ID_LENGTH then
      report("user_id_invalid", "identify() was given a userId of " .. length .. " characters; it must be 1 to "
        .. MAX_USER_ID_LENGTH .. ". Nothing changed: pass your account's own id once it exists.")
      return
    end
    identity()
    if id == userId then return end
    -- A different user is a missed logout: a new anonymous visitor first.
    if userId ~= nil and ids then
      ids.anonymousId = randomId()
      session = nil
    end
    userId = id
    if ids then save() end
    return submit("$identify", {})
  end,

  setPersonProperties = function(update)
    if not testKey then return simulator() end
    local set = checkNames(update.set, true)
    for _, field in ipairs({ "email", "name" }) do
      if update[field] ~= nil then
        set = set or {}
        set["$" .. field] = update[field] == false and NULL or update[field]
      end
    end
    local ops = { set = set, setOnce = checkNames(update.setOnce, true), unset = checkNames(update.unset, true, true) }
    if next(ops.set or {}) == nil and next(ops.setOnce or {}) == nil and next(ops.unset or {}) == nil then return end
    if ops.set and next(ops.set) == nil then ops.set = nil end
    if ops.setOnce and next(ops.setOnce) == nil then ops.setOnce = nil end
    if ops.unset and #ops.unset == 0 then ops.unset = nil end
    return submit("$set_person_properties", {}, ops)
  end,

  reset = function()
    if not testKey then return simulator() end
    userId = nil
    session = nil
    if ids then
      ids.anonymousId = randomId()
      save()
    else
      loggedOutBeforeLoad = true
    end
  end,

  setConsent = function(state)
    if not testKey then
      consent = state
      return simulator()
    end
    local from = consent
    if from == state then return end
    consent = state
    if state == "denied" then
      -- Withdrawal deletes what is stored, from any state.
      queue, held, ids, userId, session = {}, {}, nil, nil, nil
      loggedOutBeforeLoad = false
      local path = idPath()
      if path then os.remove(path) end
      return
    end
    if permitted() then
      identity()
      if userId then save() end
      releaseHeld()
    end
  end,

  getConsent = function() return consent end,
  getAnonymousId = function() return testKey and permitted() and identity() and ids.anonymousId or nil end,
  getDeviceId = function() return testKey and permitted() and identity() and ids.deviceId or nil end,
  getSessionId = function()
    if not testKey or not session or sessionOver(session, nowMs()) then return nil end
    return session.id
  end,

  -- Experiments are not run in the Simulator: a game takes its default path,
  -- answered after the call returns, as on a device.
  getExperiment = function(name, id)
    if not testKey then simulator() end
    if not dispatcher then return end
    later(function()
      dispatcher({ kind = "experiment", id = id, experiment = name, status = "unavailable", participating = false })
    end)
  end,
  cachedExperiment = function()
    if not testKey then simulator() end
    return nil
  end,

  -- A game may wait for its flush callback, so it always runs: once what was queued is sent, or an upload failed.
  flush = function(id)
    if not testKey then simulator() end
    flush(id)
  end,
}

return api(native)
