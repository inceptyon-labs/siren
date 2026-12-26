import Foundation
import Testing

@testable import API

/// A new install removes the sign-ins an earlier one left in the Keychain. Someone who updates must keep
/// theirs, so anything an earlier launch leaves behind counts as having run before.
final class LeftoverSignInsTests {
  private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  private let suite = UUID().uuidString
  private var settings: UserDefaults { UserDefaults(suiteName: suite)! }

  deinit {
    try? FileManager.default.removeItem(at: folder)
    UserDefaults.standard.removePersistentDomain(forName: suite)
  }

  private func hasRunBefore() -> Bool {
    LeftoverSignIns.hasRunBefore(
      bundleID: "com.example.app",
      settings: settings,
      preferences: folder.appending(path: "Preferences"),
      appGroup: folder.appending(path: "Group")
    )
  }

  private func create(_ path: String) throws {
    let file = folder.appending(path: path)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: file)
  }

  @Test func aNewInstallHasNotRunBefore() throws {
    #expect(!hasRunBefore())

    try create("Preferences/com.apple.example.plist")
    try create("Group/Library/Caches/file")
    #expect(!hasRunBefore())
  }

  @Test(arguments: [
    "Preferences/com.example.app.plist",
    "Preferences/connection.first.plist",
    "Group/first/AudiobookshelfData.sqlite",
  ])
  func aFileFromAnEarlierLaunchKeepsTheSignIns(path: String) throws {
    try create(path)
    #expect(hasRunBefore())
  }

  @Test(arguments: ["siren.hasLaunched", "audiobookshelf_active_server_id"])
  func aSettingFromAnEarlierLaunchKeepsTheSignIns(key: String) {
    settings.set("value", forKey: key)
    #expect(hasRunBefore())
  }

  @Test func aFolderThatCannotBeReadKeepsTheSignIns() throws {
    try create("Preferences")
    #expect(hasRunBefore())
  }
}
