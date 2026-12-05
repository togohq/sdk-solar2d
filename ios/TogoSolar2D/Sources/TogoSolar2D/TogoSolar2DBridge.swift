import Foundation

@_spi(Wrapper) import Togo

/// The Objective-C face of the Togo iOS SDK for plugin.togohq's Lua bridge.
///
/// The Lua bridge turns a Lua table into an `NSDictionary` of strings, `NSNumber`s
/// (a boolean as a CFBoolean) and nested dictionaries; this turns those into the
/// SDK's types, and the SDK's errors back into dictionaries the Lua side reads.
/// Everything here is conversion: sessions, the queue, consent and the app
/// lifecycle are the SDK's.
@objc(TogoSolar2DBridge)
public final class TogoSolar2DBridge: NSObject {
  /// Called with `{ kind = "error", ... }`, `{ kind = "flush", id = N }` or
  /// `{ kind = "experiment", id = N, ... }`, always on the main thread, where
  /// Solar2D runs Lua.
  public typealias Dispatch = @Sendable ([String: Any]) -> Void

  @objc public static func setup(options: [String: Any], dispatch: @escaping Dispatch) {
    Togo.setup(config(options) { error in onMain(dispatch, errorEvent(error)) })
  }

  /// The three calls that send an event return its id, or `nil` when there is none.
  @objc public static func track(_ eventName: String, properties: [String: Any]) -> String? {
    Togo.track(eventName, properties: Self.properties(properties))
  }

  @objc public static func identify(_ userId: String) -> String? {
    Togo.identify(userId)
  }

  @objc public static func setPersonProperties(_ update: [String: Any]) -> String? {
    Togo.setPersonProperties(personUpdate(update))
  }

  @objc public static func reset() {
    Togo.reset()
  }

  /// The wire spelling: `not_required`, `pending`, `granted` or `denied`.
  @objc public static func setConsent(_ state: String) {
    guard let consent = TogoConsent(rawValue: state) else { return }
    Togo.setConsent(consent)
  }

  @objc public static func consent() -> String { Togo.getConsent().rawValue }
  @objc public static func anonymousId() -> String? { Togo.getAnonymousId() }
  @objc public static func deviceId() -> String? { Togo.getDeviceId() }
  @objc public static func sessionId() -> String? { Togo.getSessionId() }

  @objc public static func flush(_ id: Int, dispatch: @escaping Dispatch) {
    Togo.flush { onMain(dispatch, ["kind": "flush", "id": id]) }
  }

  @objc public static func getExperiment(_ name: String, id: Int, dispatch: @escaping Dispatch) {
    Togo.getExperiment(name) { result in onMain(dispatch, experimentEvent(result, id: id)) }
  }

  /// The stored answer as the Lua side reads it, or `nil` when there is none.
  @objc public static func cachedExperiment(_ name: String) -> [String: Any]? {
    Togo.cachedExperiment(name).map { experiment($0) }
  }

  // MARK: - Conversion, tested on its own

  /// `togo.init`'s plain options as a `TogoConfig`, naming the wrapper.
  static func config(_ options: [String: Any], onError: @escaping @Sendable (TogoError) -> Void)
    -> TogoConfig
  {
    var config = TogoConfig(writeKey: options["writeKey"] as? String ?? "")
    if let endpoint = options["endpoint"] as? String, let url = URL(string: endpoint) {
      config.endpoint = url
    }
    if let seconds = (options["sessionTimeoutSeconds"] as? NSNumber)?.doubleValue {
      config.sessionTimeout = seconds
    }
    if let wire = options["consent"] as? String, let consent = TogoConsent(rawValue: wire) {
      config.consent = consent
    }
    if let max = (options["consentBufferMaxEvents"] as? NSNumber)?.intValue {
      config.consentBufferMaxEvents = max
    }
    if let map = options["defaultProperties"] as? [String: Any] {
      config.defaultProperties = properties(map)
    }
    config.appVersion = options["appVersion"] as? String
    config.appBuild = options["appBuild"] as? String
    if let names = options["experiments"] as? [Any] {
      config.experiments = names.compactMap { $0 as? String }
    }
    if let endpoint = options["assignEndpoint"] as? String, let url = URL(string: endpoint) {
      config.assignEndpoint = url
    }
    if let name = options["sdkName"] as? String, let version = options["sdkVersion"] as? String {
      config.wrapper = TogoWrapper(name: name, version: version)
    }
    config.onError = onError
    return config
  }

  /// A property map. A Lua number is a double: a whole one within 2^53 is an
  /// integer, as JSON writes it, and any other a double.
  static func properties(_ map: [String: Any]) -> TogoProperties {
    var out: TogoProperties = [:]
    for (key, value) in map {
      if let value = self.value(value) { out[key] = value }
    }
    return out
  }

  static func value(_ value: Any) -> TogoValue? {
    switch value {
    case let string as String:
      return .string(string)
    case let number as NSNumber:
      if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
      let double = number.doubleValue
      guard double.isFinite else { return nil }
      if double.rounded() == double, abs(double) <= 9_007_199_254_740_992 {
        return .int(Int(double))
      }
      return .double(double)
    default:
      return nil
    }
  }

  /// `email` and `name`: a string sets it, `false` removes it, absent leaves it.
  static func personUpdate(_ update: [String: Any]) -> PersonPropertyUpdate {
    func typed(_ key: String) -> String?? {
      switch update[key] {
      case let string as String: return .some(string)
      case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID() && !number.boolValue:
        return .some(nil)
      default: return nil
      }
    }
    return PersonPropertyUpdate(
      email: typed("email"), name: typed("name"),
      set: (update["set"] as? [String: Any]).map(properties),
      setOnce: (update["setOnce"] as? [String: Any]).map(properties),
      unset: update["unset"] as? [String])
  }

  /// An experiment's answer as the Lua side reads it. `participating` is a
  /// CFBoolean, which the Lua bridge pushes as a boolean; no variant, no key.
  static func experiment(_ result: TogoExperiment) -> [String: Any] {
    var event: [String: Any] = [
      "experiment": result.experiment, "status": result.status.rawValue,
      "participating": NSNumber(value: result.participating),
    ]
    if let variant = result.variant { event["variant"] = variant }
    return event
  }

  static func experimentEvent(_ result: TogoExperiment, id: Int) -> [String: Any] {
    var event = experiment(result)
    event["kind"] = "experiment"
    event["id"] = id
    return event
  }

  /// A `TogoError` as the Lua side's onError reads it.
  static func errorEvent(_ error: TogoError) -> [String: Any] {
    var event: [String: Any] = [
      "kind": "error", "code": error.code.rawValue, "message": error.message,
      "eventIds": error.eventIds,
    ]
    if let name = error.eventName { event["eventName"] = name }
    if let property = error.property { event["property"] = property }
    return event
  }

  private static func onMain(_ dispatch: @escaping Dispatch, _ event: [String: Any]) {
    let box = UncheckedEvent(event)
    DispatchQueue.main.async { dispatch(box.event) }
  }
}

/// A dictionary of plain values crossing to the main thread.
private struct UncheckedEvent: @unchecked Sendable {
  let event: [String: Any]
  init(_ event: [String: Any]) { self.event = event }
}
