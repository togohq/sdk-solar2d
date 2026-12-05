-- plugin.togohq — the Togo AI SDK for Solar2D: the Lua API.
--
-- A thin layer over the native SDKs, never a third implementation: the offline
-- queue, sessions, consent, identity storage and the app lifecycle events are
-- sdk-ios's and sdk-android's. What lives here is what only Lua can do — check
-- the arguments a Lua caller passes, turn a Lua table into the plain values a
-- native bridge can carry, and run a callback on the Lua thread.
--
-- This one file runs in three places. The iOS and Android plugins embed it and
-- call it with their native bridge; the Solar2D Simulator's file calls it with
-- a Lua bridge that sends test events only. The chunk is called with that
-- bridge and returns the module.
--
-- Solar2D runs Lua 5.1, so this file is Lua 5.1, and the tests run it there.

local native = ...

-- Wire format, permanent once published: the server reads a batch that names
-- sdk-solar2d as a wrapper SDK and takes its platform from the device.
local SDK_NAME = "sdk-solar2d"
-- The plugin's own semver, set by the release.
local SDK_VERSION = "1.3.0"

local togo = { VERSION = SDK_VERSION }

-- The four consent states, spelled as Solar2D spells its own values (camelCase:
-- "applicationResume"), and the native SDKs' wire spelling for each.
local CONSENT_TO_NATIVE = {
  notRequired = "not_required",
  pending = "pending",
  granted = "granted",
  denied = "denied",
}
local CONSENT_FROM_NATIVE = {}
for lua, wire in pairs(CONSENT_TO_NATIVE) do CONSENT_FROM_NATIVE[wire] = lua end

-- Every option init() reads, and the Lua type each takes.
local OPTION_TYPES = {
  writeKey = "string",
  endpoint = "string",
  sessionTimeoutSeconds = "number",
  consent = "string",
  consentBufferMaxEvents = "number",
  defaultProperties = "table",
  appVersion = "string",
  appBuild = "string",
  onError = "function",
  experiments = "table",
  assignEndpoint = "string",
}

-- What getExperiment() answers when there is nothing to ask: before init(), or
-- for a name that is not a string of text.
local function unavailable(name)
  return { experiment = name, status = "unavailable", participating = false }
end

local initialized = false
local onError = nil
local warnedNotInitialized = false
local flushCallbacks = {}
local nextFlushId = 0
local experimentCallbacks = {}
local nextExperimentId = 0

local function log(message)
  print("[togo] " .. message)
end

-- Whether `s` is well-formed UTF-8: a native SDK's strings are Unicode, and a
-- Lua string is bytes. A name cut mid-character (string.sub on a player's
-- name) is not text a native SDK can hold -- iOS cannot make a string of it at
-- all -- so it is dropped here and reported, the same on both platforms.
-- Overlong forms, surrogates and anything past U+10FFFF are refused too.
local function isUtf8(s)
  local i, n = 1, #s
  while i <= n do
    local c = string.byte(s, i)
    local count, min
    if c < 0x80 then count, min = 0, 0
    elseif c >= 0xC2 and c <= 0xDF then count, min = 1, 0x80
    elseif c >= 0xE0 and c <= 0xEF then count, min = 2, 0x800
    elseif c >= 0xF0 and c <= 0xF4 then count, min = 3, 0x10000
    else return false end
    if i + count > n then return false end
    local code = count == 0 and c or (c % (2 ^ (6 - count)))
    for k = 1, count do
      local b = string.byte(s, i + k)
      if b < 0x80 or b > 0xBF then return false end
      code = code * 64 + (b - 0x80)
    end
    if code < min or code > 0x10FFFF or (code >= 0xD800 and code <= 0xDFFF) then return false end
    i = i + count + 1
  end
  return true
end

-- Hand a problem to onError, as the native SDKs do, on the Lua thread. A
-- callback that throws is logged and never reaches the game's own code.
local function report(problem)
  if not onError then return end
  local ok, err = pcall(onError, problem)
  if not ok then log("onError raised an error and it was ignored: " .. tostring(err)) end
end

-- Run `fn` once the current call has returned, as the native SDKs run onError:
-- Solar2D's timer, on the Lua thread, at the next frame. Outside Solar2D (no
-- timer library) it runs at once.
local function later(fn)
  local timer = rawget(_G, "timer")
  if type(timer) == "table" and type(timer.performWithDelay) == "function" then
    timer.performWithDelay(1, fn)
  else
    fn()
  end
end

-- A problem found here, in Lua, reported as a native SDK reports its own: after
-- the call that caused it has returned, and never while consent is denied —
-- a denied event is not one the game expected to be recorded.
local consentAtInit = nil -- the wire state init() is setting up with, before the bridge has one
local function reportFromLua(problem)
  if not onError then return end
  local consent = initialized and native.getConsent() or consentAtInit
  if consent == "denied" then return end
  later(function() report(problem) end)
end

-- A property map the native bridges can carry: string keys, and string, finite
-- number or boolean values. Anything else is dropped from the map and reported,
-- because a native SDK cannot send a Lua table or function as a value, and the
-- edge would refuse a batch carrying one.
-- `person` is true for a person's properties: their names have codes of their
-- own (person_property_name_invalid), as in every SDK.
local function plainProperties(map, what, eventName, person)
  if map == nil then return nil end
  if type(map) ~= "table" then
    log(what .. " must be a table of properties; it was a " .. type(map) .. " and was not used.")
    return nil
  end
  local out = {}
  for key, value in pairs(map) do
    if type(key) ~= "string" or not isUtf8(key) then
      local why = type(key) ~= "string" and "is not a string" or "is not valid UTF-8 text"
      log(what .. " has a key that " .. why .. "; it was dropped.")
      reportFromLua({
        code = person and "person_property_name_invalid" or "property_name_invalid",
        message = what .. " has a key that " .. why .. "; it was dropped.",
        eventIds = {},
        eventName = eventName,
      })
    else
      local kind = type(value)
      local finite = kind == "number" and value == value and value ~= math.huge and value ~= -math.huge
      if (kind == "string" and isUtf8(value)) or kind == "boolean" or finite then
        out[key] = value
      else
        local shown = string.sub(key, 1, 64)
        local message = kind == "string"
          and (what .. ' "' .. shown .. '" was dropped: its value is not valid UTF-8 text.')
          or (what .. ' "' .. shown .. '" was dropped: a value is a string, a finite number or a boolean, not a ' .. kind .. ".")
        log(message)
        reportFromLua({ code = "property_value_invalid", message = message, eventIds = {}, eventName = eventName, property = shown })
      end
    end
  end
  return out
end

local function requireInit(name)
  if initialized then return true end
  if not warnedNotInitialized then
    warnedNotInitialized = true
    log("togo." .. name .. "() was called before togo.init() and did nothing. Call togo.init{ writeKey = ... } first, once, in main.lua.")
  end
  return false
end

-- The native bridge calls this, on the Lua thread, with what happened.
local function dispatch(event)
  if type(event) ~= "table" then return end
  if event.kind == "error" then
    report({
      code = event.code,
      message = event.message,
      eventIds = event.eventIds or {},
      eventName = event.eventName,
      property = event.property,
    })
  elseif event.kind == "experiment" then
    local listener = experimentCallbacks[event.id]
    experimentCallbacks[event.id] = nil
    if listener then
      -- A boolean crosses some bridges as a number: 1 is true.
      local result = {
        experiment = event.experiment,
        status = event.status,
        variant = event.variant,
        participating = event.participating == true or event.participating == 1,
      }
      local ok, err = pcall(listener, result)
      if not ok then log("the getExperiment listener raised an error and it was ignored: " .. tostring(err)) end
    end
  elseif event.kind == "flush" then
    local callback = flushCallbacks[event.id]
    flushCallbacks[event.id] = nil
    if callback then
      local ok, err = pcall(callback)
      if not ok then log("the flush callback raised an error and it was ignored: " .. tostring(err)) end
    end
  end
end

--- Configure the SDK, once, in main.lua: togo.init{ writeKey = "togo_pkl_..." }.
function togo.init(options)
  if initialized then
    log("togo.init() was called again and ignored: the first configuration stands.")
    return
  end
  if type(options) ~= "table" then
    log("togo.init() takes a table: togo.init{ writeKey = \"togo_pkl_...\" }. Nothing was set up.")
    return
  end
  local plain = {}
  for key, value in pairs(options) do
    local expected = OPTION_TYPES[key]
    if expected == nil then
      log("togo.init() has no option \"" .. tostring(key) .. "\"; it was ignored.")
    elseif type(value) ~= expected then
      log("togo.init() option \"" .. key .. "\" must be a " .. expected .. "; it was a " .. type(value) .. " and was ignored.")
    elseif expected == "string" and not isUtf8(value) then
      log("togo.init() option \"" .. key .. "\" must be valid UTF-8 text; it was ignored.")
    else
      plain[key] = value
    end
  end
  if plain.consent ~= nil and CONSENT_TO_NATIVE[plain.consent] == nil then
    log("togo.init() option \"consent\" is one of notRequired, pending, granted or denied; \"" .. plain.consent .. "\" was ignored.")
    plain.consent = nil
  end
  onError = plain.onError
  plain.onError = nil
  if plain.consent then plain.consent = CONSENT_TO_NATIVE[plain.consent] end
  consentAtInit = plain.consent
  -- Whole seconds, rounded up, so both platforms get the same number: Android's
  -- SDK takes a whole number, and 0.5 truncated to 0 there would turn sessions
  -- off where iOS kept a half-second timeout. 0 or less still turns them off.
  local timeout = plain.sessionTimeoutSeconds
  if timeout ~= nil then
    if timeout ~= timeout or timeout == math.huge or timeout == -math.huge then
      log("togo.init() option \"sessionTimeoutSeconds\" must be a finite number; it was ignored.")
      plain.sessionTimeoutSeconds = nil
    elseif timeout > 0 then
      plain.sessionTimeoutSeconds = math.ceil(timeout)
    end
  end
  plain.defaultProperties = plainProperties(plain.defaultProperties, "defaultProperties")
  if plain.experiments ~= nil then
    local names = {}
    for _, name in ipairs(plain.experiments) do
      if type(name) == "string" and isUtf8(name) and name ~= "" then
        names[#names + 1] = name
      else
        log("togo.init() option \"experiments\" is a list of experiment names; an entry that is not one was ignored.")
      end
    end
    plain.experiments = names
  end
  plain.writeKey = plain.writeKey or ""
  plain.sdkName = SDK_NAME
  plain.sdkVersion = SDK_VERSION
  initialized = true
  native.setup(plain, dispatch)
end

--- Send an event: togo.track("level_complete", { level = 3 }). Returns the
--- event's id, for verify_tracking, or nil for a refused name; so do identify
--- (nil for the same user again) and setPersonProperties (nil for an empty
--- update). On a device the id comes back before the event is queued, so with
--- consent denied or a rejected key it names an event that is never sent.
function togo.track(eventName, properties)
  if not requireInit("track") then return end
  if type(eventName) ~= "string" then
    log("togo.track() takes an event name that is a string; it was a " .. type(eventName) .. " and nothing was sent.")
    return
  end
  if not isUtf8(eventName) then
    log("togo.track() takes an event name that is valid UTF-8 text; nothing was sent.")
    return
  end
  return native.track(eventName, plainProperties(properties, "togo.track() property", eventName) or {})
end

--- The signed-in user: your account id — preferably not an email address.
function togo.identify(userId)
  if not requireInit("identify") then return end
  if type(userId) ~= "string" or not isUtf8(userId) then
    log("togo.identify() takes a user id that is a string of valid UTF-8 text; it was not.")
    -- The native SDK reports it as user_id_invalid, as it would an empty id.
    userId = ""
  end
  return native.identify(userId)
end

--- Update the person's profile: { email =, name =, set =, setOnce =, unset = }.
--- email and name take a string, or false to remove it.
function togo.setPersonProperties(update)
  if not requireInit("setPersonProperties") then return end
  if type(update) ~= "table" then
    log("togo.setPersonProperties() takes a table; it was a " .. type(update) .. " and nothing was sent.")
    return
  end
  local plain = {}
  for _, field in ipairs({ "email", "name" }) do
    local value = update[field]
    if value == false or type(value) == "string" then
      plain[field] = value
    elseif value ~= nil then
      log("togo.setPersonProperties() " .. field .. " is a string, or false to remove it; it was ignored.")
    end
  end
  plain.set = plainProperties(update.set, "togo.setPersonProperties() set", nil, true)
  plain.setOnce = plainProperties(update.setOnce, "togo.setPersonProperties() setOnce", nil, true)
  if type(update.unset) == "table" then
    local keys = {}
    for _, key in ipairs(update.unset) do
      if type(key) == "string" and isUtf8(key) then keys[#keys + 1] = key end
    end
    plain.unset = keys
  elseif update.unset ~= nil then
    log("togo.setPersonProperties() unset is a list of names; it was ignored.")
  end
  return native.setPersonProperties(plain)
end

--- Call at logout: a new anonymous visitor and session; the device id stays.
function togo.reset()
  if not requireInit("reset") then return end
  native.reset()
end

--- notRequired, pending, granted or denied. granted sends what pending held;
--- denied deletes what is stored on the device.
function togo.setConsent(state)
  if not requireInit("setConsent") then return end
  local wire = CONSENT_TO_NATIVE[state]
  if wire == nil then
    log("togo.setConsent() takes notRequired, pending, granted or denied; \"" .. tostring(state) .. "\" changed nothing.")
    return
  end
  native.setConsent(wire)
end

function togo.getConsent()
  if not initialized then return "notRequired" end
  return CONSENT_FROM_NATIVE[native.getConsent()] or "notRequired"
end

function togo.getAnonymousId()
  if not initialized then return nil end
  return native.getAnonymousId()
end

function togo.getDeviceId()
  if not initialized then return nil end
  return native.getDeviceId()
end

function togo.getSessionId()
  if not initialized then return nil end
  return native.getSessionId()
end

--- Which variant of an experiment this device gets:
--- togo.getExperiment("level_select", function(result) ... end). The listener
--- gets { experiment =, status =, variant =, participating = }, on the Lua
--- thread; a nil variant means run your default path. A stored answer comes
--- back at once, offline included; with none, the network is asked for at most
--- 800 ms. A participant's first answer records the exposure, once.
function togo.getExperiment(name, listener)
  if type(listener) ~= "function" then
    log("togo.getExperiment() takes a function to call with the answer; nothing was asked.")
    return
  end
  local function answerLater(result)
    later(function()
      local ok, err = pcall(listener, result)
      if not ok then log("the getExperiment listener raised an error and it was ignored: " .. tostring(err)) end
    end)
  end
  if type(name) ~= "string" or not isUtf8(name) then
    log("togo.getExperiment() takes an experiment name that is a string of valid UTF-8 text; it was not.")
    -- The native SDKs answer an empty name not_found, as they would here.
    answerLater({ experiment = "", status = "not_found", participating = false })
    return
  end
  if not requireInit("getExperiment") then
    answerLater(unavailable(name))
    return
  end
  nextExperimentId = nextExperimentId + 1
  experimentCallbacks[nextExperimentId] = listener
  native.getExperiment(name, nextExperimentId)
end

--- The answer this device has stored for an experiment, now, with no network:
--- for choosing the first scene before anything could arrive. nil when there is
--- none — run your default path. Records the exposure as getExperiment() does.
function togo.cachedExperiment(name)
  if not initialized then return nil end
  if type(name) ~= "string" or not isUtf8(name) then
    log("togo.cachedExperiment() takes an experiment name that is a string of valid UTF-8 text; it was not.")
    return nil
  end
  local result = native.cachedExperiment(name)
  if type(result) ~= "table" then return nil end
  return {
    experiment = result.experiment,
    status = result.status,
    variant = result.variant,
    participating = result.participating == true or result.participating == 1,
  }
end

--- Send what is queued now. The callback, if any, runs once it is done.
function togo.flush(callback)
  if callback ~= nil and type(callback) ~= "function" then
    log("togo.flush() takes a function to call when done, or nothing; it was ignored.")
    callback = nil
  end
  if not requireInit("flush") then
    -- Nothing is queued before init, so the attempt is over: a game waiting on
    -- its callback still gets it, once, after this call has returned.
    if callback then
      later(function()
        local ok, err = pcall(callback)
        if not ok then log("the flush callback raised an error and it was ignored: " .. tostring(err)) end
      end)
    end
    return
  end
  nextFlushId = nextFlushId + 1
  if callback then flushCallbacks[nextFlushId] = callback end
  native.flush(nextFlushId)
end

return togo
