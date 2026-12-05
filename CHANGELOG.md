# Changelog

Every notable change to plugin.togohq, the Togo AI Solar2D plugin. The format is
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the plugin follows
[Semantic Versioning](https://semver.org/): each version is a tag of this repository, whose release
carries the plugin's files for each platform.

## [1.3.0] - 2026-12-05

The SDK now returns event IDs consistently, with updated documentation on consent handling.

### Added

- **`track()`**, **`identify()`**, and **`setPersonProperties()`** now return the event's ID on both
  devices and in the Simulator.

### Changed

- Documentation now clarifies that no event ID is returned while consent is denied, aligning
  behavior across platforms.

### Fixed

- The **`track()`** comment now correctly states when an ID names an event that is never sent.

## [1.2.0] - 2026-12-03

The Solar2D Simulator now sends test events, and several Simulator bridge issues are fixed.

### Added

- The Solar2D Simulator now sends test events through a Lua bridge when using a test key, enabling
  event verification.

### Changed

- Documentation now reflects that the Simulator sends test events with a test key, updating previous
  inaccuracies.

### Fixed

- The Simulator bridge's **`flush()`** callback now runs only after all queued events are sent,
  preventing data loss.
- The Simulator bridge now uses its own ID generator, avoiding interference with the game's
  `math.random`.
- The Simulator bridge's **`identify()`** now correctly assigns a new anonymous ID if the stored
  user differs.
- The Simulator bridge's property-name report now includes the event name, aligning with iOS
  behavior.
- The Simulator bridge no longer reports errors for reserved property names when consent is denied.

## [1.1.0] - 2026-11-26

Introduces experiment management with new API methods and improves Simulator behavior.

### Added

- **`togo.getExperiment()`** and **`togo.cachedExperiment()`** provide experiment management
  capabilities, integrating with native SDKs.

### Changed

- The Simulator now answers **`getExperiment()`** after the call returns, aligning its behavior with
  actual devices.
- The reference documentation now includes **`getExperiment`**, **`cachedExperiment`**, and related
  options.

## [1.0.0] - 2026-11-26

The first release of the Solar2D plugin, providing a comprehensive Lua API for integrating with Togo
services.

### Added

- **`plugin.togohq`**: Provides a Lua API for Togo services, including methods like `init`, `track`,
  `identify`, `setPersonProperties`, `reset`, `setConsent`, `getConsent`, and `flush`.
- The Android plugin integrates with the Togo Android SDK, handling Lua callbacks on the Lua thread.
- The iOS plugin integrates with the Togo iOS SDK, converting Lua values and handling callbacks on
  the main thread.
- A sample Solar2D game demonstrates the plugin's capabilities, with scripts for local installation
  and testing.
- The plugin includes a stub for the Solar2D Simulator, allowing development without native
  execution.

### Changed

- **Semantic versioning.** The public API is now stable: from this version on, a breaking change
  ships only in a new major version.
