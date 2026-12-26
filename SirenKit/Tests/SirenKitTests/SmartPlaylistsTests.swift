import Testing

@testable import SirenKit

@MainActor
struct SmartPlaylistsTests {
  /// Audiobookshelf's playlist update can't add or remove books, so the difference is sent separately.
  @Test func sendsTheBooksThatStartedAndStoppedMatching() {
    let changes = SmartPlaylists.changes(from: [("a", nil), ("b", nil), ("c", nil)], to: ["d", "c", "a", "e"])

    #expect(changes.added == ["d", "e"])
    #expect(changes.removed.map(\.libraryItemID) == ["b"])
  }

  @Test func sendsNothingWhenOnlyTheOrderChanged() {
    let changes = SmartPlaylists.changes(from: [("a", nil), ("b", nil)], to: ["b", "a"])

    #expect(changes.added.isEmpty)
    #expect(changes.removed.isEmpty)
  }
}
