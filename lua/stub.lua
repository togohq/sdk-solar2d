-- The native bridge for the Solar2D Simulator, where a native plugin does not
-- load: every call does nothing and sends nothing, and the first says so once.
-- build.sh appends this to togohq.lua, wrapped as `api`, to make the
-- Simulator's plugin_togohq.lua; a game's code runs unchanged in both places.

local warned = false
local dispatcher = nil
local consent = "not_required"

local function simulator()
  if warned then return end
  warned = true
  print("[togo] plugin.togohq sends events only from a device build (iOS or Android). "
    .. "In the Solar2D Simulator every call does nothing.")
end

local native = {
  setup = function(options, dispatch)
    dispatcher = dispatch
    consent = options.consent or "not_required"
    simulator()
  end,
  track = simulator,
  identify = simulator,
  setPersonProperties = simulator,
  reset = simulator,
  setConsent = function(state)
    consent = state
    simulator()
  end,
  getConsent = function() return consent end,
  getAnonymousId = function() return nil end,
  getDeviceId = function() return nil end,
  getSessionId = function() return nil end,
  -- A game branching on an experiment takes its default path in the Simulator,
  -- answered after the call returns, as on a device: at the next frame.
  getExperiment = function(name, id)
    simulator()
    if not dispatcher then return end
    local answer = function()
      dispatcher({ kind = "experiment", id = id, experiment = name, status = "unavailable", participating = false })
    end
    local timer = rawget(_G, "timer")
    if type(timer) == "table" and type(timer.performWithDelay) == "function" then
      timer.performWithDelay(1, answer)
    else
      answer()
    end
  end,
  cachedExperiment = function()
    simulator()
    return nil
  end,
  -- A game may wait for its flush callback, so the Simulator still calls it.
  flush = function(id)
    simulator()
    if dispatcher then dispatcher({ kind = "flush", id = id }) end
  end,
}

return api(native)
