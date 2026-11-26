// swift-tools-version:6.0
//
// The Swift half of plugin.togohq's iOS plugin: TogoSolar2DBridge, the
// Objective-C face of the Togo iOS SDK that the Lua bridge (Plugin/PluginLibrary.mm)
// calls. It turns the plain values a Lua table becomes into the SDK's types and
// back; behaviour stays in the SDK.
//
// The SDK is the sibling package `../../../ios` where the SDKs live together;
// elsewhere, set TOGO_SDK_IOS to its checkout. The plugin's build compiles the
// same sources into one static library (scripts/build-ios.sh); this package is
// how the adapter is tested, on macOS, with `swift test`.
import Foundation
import PackageDescription

let sdk = ProcessInfo.processInfo.environment["TOGO_SDK_IOS"] ?? "../../../ios"
// SwiftPM names a path package after its directory, lowercased: `ios` here,
// `sdk-ios` for a clone of togohq/sdk-ios. Never a fixed name.
let sdkPackage = URL(fileURLWithPath: sdk).standardized.lastPathComponent.lowercased()

let package = Package(
  name: "TogoSolar2D",
  platforms: [.iOS(.v15), .macOS(.v12)],
  products: [.library(name: "TogoSolar2D", targets: ["TogoSolar2D"])],
  dependencies: [.package(path: sdk)],
  targets: [
    .target(
      name: "TogoSolar2D", dependencies: [.product(name: "Togo", package: sdkPackage)],
      swiftSettings: [.swiftLanguageMode(.v6)]),
    .testTarget(
      name: "TogoSolar2DTests", dependencies: ["TogoSolar2D"],
      swiftSettings: [.swiftLanguageMode(.v6)]),
  ]
)
