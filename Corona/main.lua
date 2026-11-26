-- The plugin.togohq sample: a Solar2D game that sends a few events.
--
-- scripts/sample-config.sh writes togo_dev.lua with a test key and the local
-- stack's ingest (`pnpm dev`), so this never sends to production by accident.
local togo = require "plugin.togohq"

local ok, dev = pcall(require, "togo_dev")
if not ok then
	dev = { writeKey = "togo_pkt_replace_me", endpoint = nil }
	print("[sample] no togo_dev.lua: run scripts/sample-config.sh to point the sample at your local stack")
end

togo.init{
	writeKey = dev.writeKey,
	endpoint = dev.endpoint,
	onError = function( event )
		print( "[sample] onError: " .. tostring( event.code ) .. " " .. tostring( event.message ) )
	end,
}

local status = display.newText( "", display.contentCenterX, display.contentCenterY - 40, native.systemFont, 16 )
local function show()
	status.text = "session: " .. tostring( togo.getSessionId() )
	print( "[sample] session: " .. tostring( togo.getSessionId() ) )
end

-- The first scene, chosen before anything could arrive: the stored answer, or
-- the default when there is none. Asking again refreshes it for the next launch.
local theme = togo.cachedExperiment( "sample_theme" )
print( "[sample] theme: " .. tostring( theme and theme.variant or "default" ) )
togo.getExperiment( "sample_theme", function( result )
	print( "[sample] sample_theme: " .. tostring( result.status ) .. " " .. tostring( result.variant ) )
end )

togo.track( "sample_started", { level = 1, sound = true } )
timer.performWithDelay( 1000, show )

local taps = 0
local button = display.newText( "Tap to track", display.contentCenterX, display.contentCenterY + 40, native.systemFont, 24 )
button:addEventListener( "tap", function()
	taps = taps + 1
	togo.track( "sample_tapped", { taps = taps } )
	togo.flush( function() print( "[sample] flushed after tap " .. taps ) end )
	show()
	return true
end )

Runtime:addEventListener( "system", function( event )
	if event.type == "applicationResume" then
		togo.track( "sample_resumed" )
		togo.flush()
		show()
	end
end )
