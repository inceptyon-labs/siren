import Foundation
import Security

/// Each profile's ReadMeABook address and API token. The token is a credential, so it lives in
/// the Keychain (this device only); the address lives in UserDefaults. Keyed by the
/// Audiobookshelf connection, so every person on a shared phone has their own.
public struct RequestsAccount: Sendable, Equatable {
  public let url: URL
  public let token: String
  /// Sent with every request, for a proxy in front of ReadMeABook (a Cloudflare Access service
  /// token, say). Kept in the Keychain beside the token.
  public let headers: [String: String]  // SIREN

  public init(url: URL, token: String, headers: [String: String] = [:]) {
    self.url = url
    self.token = token
    self.headers = headers
  }

  private static let service = "com.inceptyon.siren.readmeabook"

  private static func urlKey(_ profileID: String) -> String { "siren.requests.url.\(profileID)" }

  /// Nil when the profile has no address or its token can't be read from the Keychain.
  public static func load(profileID: String) -> RequestsAccount? {
    guard let address = UserDefaults.standard.string(forKey: urlKey(profileID)),
      let url = URL(string: address),
      let token = readToken(profileID)
    else { return nil }
    let headers = readToken(headersKey(profileID))
      .flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) }
    return RequestsAccount(url: url, token: token, headers: headers ?? [:])
  }

  /// Throws when a Keychain write fails; the address has been saved by then.
  public func save(profileID: String) throws {
    UserDefaults.standard.set(url.absoluteString, forKey: Self.urlKey(profileID))
    try Self.writeToken(token, profileID: profileID)
    if headers.isEmpty {
      SecItemDelete(Self.query(Self.headersKey(profileID)) as CFDictionary)
    } else {
      let json = String(decoding: try JSONEncoder().encode(headers), as: UTF8.self)
      try Self.writeToken(json, profileID: Self.headersKey(profileID))
    }
  }

  public static func remove(profileID: String) {
    UserDefaults.standard.removeObject(forKey: urlKey(profileID))
    SecItemDelete(query(profileID) as CFDictionary)
    SecItemDelete(query(headersKey(profileID)) as CFDictionary)
  }

  /// The Keychain account the headers are kept under.
  private static func headersKey(_ profileID: String) -> String { "\(profileID).headers" }

  private static func query(_ profileID: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: profileID,
    ]
  }

  private static func readToken(_ profileID: String) -> String? {
    var request = query(profileID)
    request[kSecReturnData as String] = true
    request[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data
    else { return nil }
    return String(data: data, encoding: .utf8)
  }

  /// Updates the stored token in place, so a failed write leaves the old one.
  private static func writeToken(_ token: String, profileID: String) throws {
    let attributes: [String: Any] = [
      kSecValueData as String: Data(token.utf8),
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    var status = SecItemUpdate(query(profileID) as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(query(profileID).merging(attributes) { $1 } as CFDictionary, nil)
    }
    guard status == errSecSuccess else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
  }
}
