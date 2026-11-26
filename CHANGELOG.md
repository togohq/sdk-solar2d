# Changelog

Every notable change to plugin.togohq, the Togo AI Solar2D plugin. The format is
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the plugin follows
[Semantic Versioning](https://semver.org/): each version is a tag of this repository, whose release
carries the plugin's files for each platform.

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
