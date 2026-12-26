import Foundation
import Security

// SIREN: iOS keeps an app's Keychain items when the app is deleted, so installing it again would sign in
// whoever used it before. The first launch of a new install removes them. When it isn't certain that the
// install is new, they stay.
enum LeftoverSignIns {
  static let hasLaunchedKey = "siren.hasLaunched"

  /// The Audiobookshelf connections, and the ReadMeABook accounts that SirenKit's `RequestsAccount` saves.
  private static let services = ["com.inceptyon.siren", "com.inceptyon.siren.readmeabook"]

  static func removeOnFreshInstall() {
    // An extension has its own settings, so it can't tell whether the app has run before.
    guard let bundleID = Bundle.main.bundleIdentifier, Bundle.main.bundleURL.pathExtension != "appex" else { return }

    let hasRunBefore = hasRunBefore(
      bundleID: bundleID,
      settings: .standard,
      preferences: URL.libraryDirectory.appending(path: "Preferences"),
      appGroup: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.inceptyon.siren")
    )
    guard !hasRunBefore, services.allSatisfy(removeItems) else { return }

    UserDefaults.standard.set(true, forKey: hasLaunchedKey)
  }

  /// Looks for anything an earlier launch of any version leaves behind. Files count by name alone, because
  /// settings read as empty before the first unlock after a restart.
  static func hasRunBefore(bundleID: String, settings: UserDefaults, preferences: URL, appGroup: URL?) -> Bool {
    let keys = [hasLaunchedKey, AuthenticationService.Keys.activeServerID]
    if keys.contains(where: { settings.object(forKey: $0) != nil }) { return true }

    do {
      let settingsFiles = try names(in: preferences)
      if settingsFiles.contains(where: { $0 == "\(bundleID).plist" || $0.hasPrefix("connection.") }) { return true }

      guard let appGroup else { return false }
      return try names(in: appGroup).contains { folder in
        let database = appGroup.appending(path: folder).appending(path: "AudiobookshelfData.sqlite")
        return FileManager.default.fileExists(atPath: database.path)
      }
    } catch {
      return true
    }
  }

  private static func names(in folder: URL) throws -> [String] {
    do {
      return try FileManager.default.contentsOfDirectory(atPath: folder.path)
    } catch CocoaError.fileReadNoSuchFile {
      return []
    }
  }

  /// False when the Keychain can't be read, so its items stay.
  private static func removeItems(of service: String) -> Bool {
    let items: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
    ]
    let read = items.merging([kSecReturnData as String: true]) { $1 }
    var data: CFTypeRef?

    switch SecItemCopyMatching(read as CFDictionary, &data) {
    case errSecItemNotFound: return true
    case errSecSuccess: return SecItemDelete(items as CFDictionary) == errSecSuccess
    default: return false
    }
  }
}
