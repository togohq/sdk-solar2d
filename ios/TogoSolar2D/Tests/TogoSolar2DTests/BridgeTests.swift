import Foundation
import XCTest

@_spi(Wrapper) import Togo
@testable import TogoSolar2D

/// The conversions between what the Lua bridge hands over and the SDK's types.
final class BridgeTests: XCTestCase {
  func testOptionsBecomeAConfigThatNamesTheWrapper() {
    let config = TogoSolar2DBridge.config(
      [
        "writeKey": "togo_pkt_x", "endpoint": "http://127.0.0.1:8799",
        "sessionTimeoutSeconds": NSNumber(value: 600.0), "consent": "pending",
        "consentBufferMaxEvents": NSNumber(value: 7.0), "appVersion": "4.2", "appBuild": "42",
        "defaultProperties": ["surface": "game"], "sdkName": "sdk-solar2d", "sdkVersion": "1.0.0",
      ], onError: { _ in })
    XCTAssertEqual(config.writeKey, "togo_pkt_x")
    XCTAssertEqual(config.endpoint.absoluteString, "http://127.0.0.1:8799")
    XCTAssertEqual(config.sessionTimeout, 600)
    XCTAssertEqual(config.consent, .pending)
    XCTAssertEqual(config.consentBufferMaxEvents, 7)
    XCTAssertEqual(config.appVersion, "4.2")
    XCTAssertEqual(config.appBuild, "42")
    XCTAssertEqual(config.defaultProperties, ["surface": .string("game")])
    XCTAssertEqual(config.wrapper, TogoWrapper(name: "sdk-solar2d", version: "1.0.0"))
    XCTAssertNotNil(config.onError)
  }

  func testMissingOptionsKeepTheSdksDefaults() {
    let config = TogoSolar2DBridge.config([:], onError: { _ in })
    XCTAssertEqual(config.writeKey, "")
    XCTAssertEqual(config.endpoint, TogoConfig.defaultEndpoint)
    XCTAssertEqual(config.sessionTimeout, 1800)
    XCTAssertEqual(config.consent, .notRequired)
    XCTAssertNil(config.wrapper)
  }

  func testAConsentTheSdkDoesNotKnowKeepsTheDefault() {
    let config = TogoSolar2DBridge.config(["consent": "notRequired"], onError: { _ in })
    XCTAssertEqual(config.consent, .notRequired)
    XCTAssertEqual(TogoSolar2DBridge.config(["consent": "yes"], onError: { _ in }).consent, .notRequired)
  }

  func testLuaNumbersBooleansAndStringsKeepTheirTypes() {
    let props = TogoSolar2DBridge.properties([
      "level": NSNumber(value: 3.0), "stars": NSNumber(value: 2.5), "perfect": NSNumber(value: true),
      "lost": NSNumber(value: false), "world": "jungle", "zero": NSNumber(value: 0.0),
    ])
    XCTAssertEqual(props["level"], .int(3))
    XCTAssertEqual(props["stars"], .double(2.5))
    XCTAssertEqual(props["perfect"], .bool(true))
    XCTAssertEqual(props["lost"], .bool(false))
    XCTAssertEqual(props["world"], .string("jungle"))
    XCTAssertEqual(props["zero"], .int(0), "a zero is a number, never a boolean")
  }

  func testAWholeNumberPast2To53StaysADouble() {
    let big = 1e300
    XCTAssertEqual(TogoSolar2DBridge.value(NSNumber(value: big)), .double(big))
    XCTAssertNil(TogoSolar2DBridge.value(NSNumber(value: Double.nan)))
    XCTAssertNil(TogoSolar2DBridge.value(NSNumber(value: Double.infinity)))
  }

  func testAValueTheSdkCannotCarryIsLeftOut() {
    let props = TogoSolar2DBridge.properties(["nested": ["a": 1], "ok": "yes"])
    XCTAssertEqual(props, ["ok": .string("yes")])
  }

  func testAPersonUpdateSetsRemovesAndLeavesTheTypedFields() {
    let update = TogoSolar2DBridge.personUpdate([
      "email": "a@b.co", "name": NSNumber(value: false), "set": ["plan": "pro"],
      "setOnce": ["first": "2026"], "unset": ["old"],
    ])
    XCTAssertEqual(update.email, .some("a@b.co"))
    XCTAssertEqual(update.name, .some(nil), "false removes it")
    XCTAssertEqual(update.set, ["plan": .string("pro")])
    XCTAssertEqual(update.setOnce, ["first": .string("2026")])
    XCTAssertEqual(update.unset, ["old"])
    let untouched = TogoSolar2DBridge.personUpdate([:])
    XCTAssertNil(untouched.email ?? nil)
    XCTAssertTrue(untouched.email == nil, "absent leaves it alone")
  }

  func testAnErrorBecomesWhatOnErrorReads() {
    let error = TogoError(
      code: .eventNameReserved, message: "m", eventIds: ["e1"], eventName: "$x", property: "p")
    let event = TogoSolar2DBridge.errorEvent(error)
    XCTAssertEqual(event["kind"] as? String, "error")
    XCTAssertEqual(event["code"] as? String, "event_name_reserved")
    XCTAssertEqual(event["message"] as? String, "m")
    XCTAssertEqual(event["eventIds"] as? [String], ["e1"])
    XCTAssertEqual(event["eventName"] as? String, "$x")
    XCTAssertEqual(event["property"] as? String, "p")
  }
}
