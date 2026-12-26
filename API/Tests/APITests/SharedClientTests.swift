import Foundation
import Testing

@testable import API

/// Tests that use `Audiobookshelf.shared`. They run one at a time, because it has one active sign-in.
@Suite(.serialized)
struct SharedClientTests {}

@MainActor
func addServer(_ id: String, at url: URL, token: Credentials? = nil, headers: [String: String] = [:]) {
  let connection = Connection(id: id, serverURL: url, token: token ?? .apiKey(key: id), customHeaders: headers)
  Audiobookshelf.shared.authentication.servers[id] = Server(connection: connection)
}

@MainActor
func signIn(_ id: String, at url: URL, token: Credentials? = nil) throws {
  addServer(id, at: url, token: token)
  try Audiobookshelf.shared.authentication.switchToServer(id)
}

@MainActor
func signOut(_ id: String) {
  Audiobookshelf.shared.authentication.removeServer(id)
}

@MainActor
func signOutEverywhere() {
  for id in Audiobookshelf.shared.authentication.servers.keys { signOut(id) }
}

/// A token in Audiobookshelf's format, unsigned: the app reads only its `type` and `exp`.
/// `id` makes it differ from other tokens.
func jwt(_ type: String, _ id: String = "", expiresIn seconds: TimeInterval = 3600) -> String {
  let expiry = Int(Date().timeIntervalSince1970 + seconds)
  let payload = Data(#"{"type":"\#(type)","id":"\#(id)","exp":\#(expiry)}"#.utf8).base64EncodedString()
  return "header." + payload.replacingOccurrences(of: "=", with: "") + ".signature"
}

/// The server's answer to a sign-in. `tokens` go in its `user`.
func authorized(_ tokens: [String: String] = [:]) -> String {
  let fields = tokens.map { #""\#($0.key)": "\#($0.value)", "# }.joined()
  return """
    {"user": {\(fields)"username": "guest", "type": "user", "mediaProgress": [], "bookmarks": [],
      "permissions": {"update": true, "delete": false, "download": true}},
     "ereaderDevices": [], "serverSettings": {"id": "s", "version": "2.30.0", "sortingIgnorePrefix": false}}
    """
}

extension Credentials {
  var refreshToken: String? {
    if case .bearer(_, let refreshToken, _, _) = self { refreshToken } else { nil }
  }
}
