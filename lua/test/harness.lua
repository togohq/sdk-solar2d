-- A tiny test runner for plain Lua 5.1, with no dependency: test.lua files
-- call `test(name, fn)`; `run.lua` loads each and exits non-zero on a failure.

local harness = { tests = {}, here = nil }

function harness.test(name, fn)
  harness.tests[#harness.tests + 1] = { name = name, fn = fn }
end

function harness.eq(actual, expected, label)
  if actual ~= expected then
    error((label or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
  end
end

function harness.same(actual, expected, label)
  local function show(v)
    if type(v) ~= "table" then return tostring(v) end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. show(v[k]) end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  if show(actual) ~= show(expected) then
    error((label or "value") .. ": expected " .. show(expected) .. ", got " .. show(actual), 2)
  end
end

-- A fresh module over a recording fake bridge. `lines` catches print().
function harness.load(api)
  local calls = {}
  local fake = { calls = calls, consent = "not_required", sessionId = "s-1", cached = {} }
  local function record(name)
    return function(...)
      calls[#calls + 1] = { name = name, args = { ... } }
      return "id-" .. name
    end
  end
  fake.native = {
    setup = function(options, dispatch)
      fake.options = options
      -- As the native SDKs do: the consent init() names is the state from then on.
      fake.consent = options.consent or "not_required"
      -- The bridge calls dispatch from outside any module call: catch its lines too.
      fake.dispatch = function(event)
        local saved = print
        print = function(line) fake.lines[#fake.lines + 1] = tostring(line) end
        local ok, err = pcall(dispatch, event)
        print = saved
        if not ok then error(err, 2) end
      end
      calls[#calls + 1] = { name = "setup", args = { options } }
    end,
    track = record("track"),
    identify = record("identify"),
    setPersonProperties = record("setPersonProperties"),
    reset = record("reset"),
    setConsent = function(state)
      fake.consent = state
      calls[#calls + 1] = { name = "setConsent", args = { state } }
    end,
    getConsent = function() return fake.consent end,
    getAnonymousId = function() return "a-1" end,
    getDeviceId = function() return "d-1" end,
    getSessionId = function() return fake.sessionId end,
    flush = record("flush"),
    getExperiment = record("getExperiment"),
    -- What the native SDK has stored, per name: a test sets fake.cached[name].
    cachedExperiment = function(name)
      calls[#calls + 1] = { name = "cachedExperiment", args = { name } }
      return fake.cached[name]
    end,
  }
  local lines = {}
  -- Solar2D's timer library, faked: what the module defers runs on h.tick(fake),
  -- as the next frame would, so a test sees it never runs inside the call.
  fake.timers = {}
  timer = {
    performWithDelay = function(_, fn)
      fake.timers[#fake.timers + 1] = fn
    end,
  }
  local realPrint = print
  print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring(select(i, ...)) end
    lines[#lines + 1] = table.concat(parts, " ")
  end
  local chunk = assert(loadfile(api))
  local ok, module = pcall(chunk, fake.native)
  print = realPrint
  assert(ok, module)
  fake.lines = lines
  -- Every call through the module records its print() lines too.
  local wrapped = {}
  for k, v in pairs(module) do
    if type(v) == "function" then
      wrapped[k] = function(...)
        local saved = print
        print = function(...)
          local parts = {}
          for i = 1, select("#", ...) do parts[#parts + 1] = tostring(select(i, ...)) end
          lines[#lines + 1] = table.concat(parts, " ")
        end
        local results = { pcall(v, ...) }
        print = saved
        if not results[1] then error(results[2], 2) end
        return unpack(results, 2)
      end
    else
      wrapped[k] = v
    end
  end
  return wrapped, fake
end

-- The next frame: run what the module deferred, catching its print() lines.
function harness.tick(fake)
  local pending = fake.timers
  fake.timers = {}
  local saved = print
  print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring(select(i, ...)) end
    fake.lines[#fake.lines + 1] = table.concat(parts, " ")
  end
  for _, fn in ipairs(pending) do fn() end
  print = saved
end

function harness.callsNamed(fake, name)
  local out = {}
  for _, call in ipairs(fake.calls) do
    if call.name == name then out[#out + 1] = call end
  end
  return out
end

function harness.linesMatching(fake, pattern)
  local n = 0
  for _, line in ipairs(fake.lines) do
    if string.find(line, pattern, 1, true) then n = n + 1 end
  end
  return n
end

return harness
