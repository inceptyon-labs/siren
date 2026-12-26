import Logging

/// What `OIDCAuthenticationManager.swift` logs to. That file is the app's own, linked into this
/// folder, because the app target has no unit tests.
enum AppLogger {
  static let authentication = Logger(label: "authentication")
}
