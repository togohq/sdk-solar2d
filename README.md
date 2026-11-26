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

The plugin needs iOS 15 and Android 5.0 (API 21), the minimums of the SDKs underneath. In the
Solar2D Simulator every call does nothing and says so once: events are sent from a device build.

## The API

| Call                                                                     | What it does                                                                                                                                                                                          |
| ------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `togo.init{ writeKey = … }`                                              | Once, in `main.lua`. Options below.                                                                                                                                                                   |
| `togo.track( name, properties )`                                         | An event. Property values are strings, finite numbers or booleans.                                                                                                                                    |
| `togo.identify( userId )`                                                | The signed-in player: your opaque account id, never an email address.                                                                                                                                 |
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

## Building the plugin

`scripts/build.sh` builds each platform's files under `build/plugin` (iOS needs Xcode, Android the
Android SDK, both Solar2D Native — `CORONA_NATIVE`, default `/Applications/Corona-3731/Native`), and
`scripts/install-local.sh` puts them in `~/Solar2DPlugins/ai.togohq/plugin.togohq`, which Solar2D
reads before any other source. `scripts/test.sh` runs the tests that need no Solar2D.

The sample game in `Corona/` runs through Solar2D Native's own projects: `ios/App.xcodeproj` and
`android/`. `scripts/sample-config.sh <test key> <port>` points it at a local ingest.

## License

Apache-2.0
