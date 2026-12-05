# plugin.togohq — Togo AI for Solar2D

Product analytics for Solar2D games on iOS and Android. A Lua API over the Togo iOS and Android
SDKs: the offline queue, sessions, consent, device identity and the app lifecycle events are
theirs, and work in a Solar2D game with no extra code.

```lua
local togo = require "plugin.togohq"

togo.init{ writeKey = "togo_pkl_..." }
togo.track( "level_complete", { level = 3, stars = 2 } )
togo.identify( "player-1842" )
```

## Install

In `build.settings`:

```lua
settings = {
    plugins = {
        ["plugin.togohq"] = { publisherId = "ai.togohq" },
    },
    iphone = { plist = { MinimumOSVersion = "15.0" } },
    android = { minSdkVersion = "21" },
}
```

The plugin needs iOS 15 and Android 5.0 (API 21), the minimums of the SDKs underneath.

**In the Solar2D Simulator** the plugin sends test events itself, from Lua, so a game's tracking can
be checked with no device: give `togo.init` a test key (`togo_pkt_…`) and the events reach the test
inspector, where `verify_tracking` reads them. With any other key every call does nothing and says
so once, so nothing from a laptop reaches your charts. Experiments answer `unavailable` there. To
run a game in the Simulator from a terminal on macOS, where every `print()` line goes to stdout:

```bash
"/Applications/Corona-3731/Corona Simulator.app/Contents/MacOS/Corona Simulator" \
  -no-console YES -project /path/to/game/main.lua -skin iPhone6
```

`-skin` names a file in the Simulator's `Skins` folder (`Galaxy-Note20-Ultra` for Android).
`os.exit()` ends the game but not the Simulator, so stop the process when you are done.

## The API

| Call                                                                     | What it does                                                                                                                                                                                          |
| ------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `togo.init{ writeKey = … }`                                              | Once, in `main.lua`. Options below.                                                                                                                                                                   |
| `togo.track( name, properties )`                                         | An event. Property values are strings, finite numbers or booleans.                                                                                                                                    |
| `togo.identify( userId )`                                                | The signed-in player: your account id — preferably not an email address.                                                                                                                              |
| `togo.setPersonProperties{ email =, name =, set =, setOnce =, unset = }` | The person's profile. `email` and `name` take a string, or `false` to remove it.                                                                                                                      |
| `togo.reset()`                                                           | At logout: a new anonymous player and session; the device id stays.                                                                                                                                   |
| `togo.setConsent( state )` / `togo.getConsent()`                         | `"notRequired"`, `"pending"`, `"granted"` or `"denied"`.                                                                                                                                              |
| `togo.getAnonymousId()`, `togo.getDeviceId()`, `togo.getSessionId()`     | The ids the SDK holds, or `nil`.                                                                                                                                                                      |
| `togo.flush( callback )`                                                 | Send what is queued now; `callback` runs when the upload is done.                                                                                                                                     |
| `togo.getExperiment( name, listener )`                                   | Which variant this device gets: `listener` runs with `{ experiment, status, variant, participating }`. A stored answer comes back at once, offline included; a `nil` variant means your default path. |
| `togo.cachedExperiment( name )`                                          | The stored answer, now, with no network — for choosing the first scene — or `nil`. Records the exposure as `getExperiment` does.                                                                      |

`init` options: `writeKey`, `endpoint`, `sessionTimeoutSeconds` (default 1800; `0` turns sessions
off), `consent` (default `"notRequired"`), `consentBufferMaxEvents`, `defaultProperties`,
`appVersion`, `appBuild`, `experiments` (names fetched whenever the game comes to the foreground,
with no exposure recorded), `assignEndpoint`, and `onError`, a function called with `{ code, message, eventIds,
eventName, property }` for every event, or part of one, that will not be recorded.

Define `defaultProperties` like any other event property. They are on every `togo.track()` event, so list each one in
every event's definition.

## Building the plugin

`scripts/build.sh` builds each platform's files under `build/plugin` (iOS needs Xcode, Android the
Android SDK, both Solar2D Native — `CORONA_NATIVE`, default `/Applications/Corona-3731/Native`), and
`scripts/install-local.sh` puts them in `~/Solar2DPlugins/ai.togohq/plugin.togohq`, which Solar2D
reads before any other source. `scripts/test.sh` runs the tests that need no Solar2D.

The sample game in `Corona/` runs through Solar2D Native's own projects: `ios/App.xcodeproj` and
`android/`. `scripts/sample-config.sh <test key> <port>` points it at a local ingest.

## License

Apache-2.0
