import API
import Foundation
import Testing

@testable import Models

/// Part of the progress suite, so it never switches databases while one of those tests runs.
extension MediaProgressSyncTests {
  @Test func bookmarksFollowTheServerExceptUnsentChanges() throws {
    try Bookmark(bookID: "book", time: 10, title: "old", status: .synced).save()
    try Bookmark(bookID: "book", time: 20, title: "edited here", status: .pending).save()

    try Bookmark.syncFromAPI(
      userData: user(bookmarks: [(10, "new"), (20, "old"), (30, "deleted here"), (40, "added"), (40, "added")]),
      deleted: [Bookmark.pendingKey(bookID: "book", time: 30)]
    )

    let bookmarks = try Bookmark.fetch(bookID: "book")
    #expect(bookmarks.map(\.time) == [10, 20, 40])
    #expect(bookmarks.map(\.title) == ["new", "edited here", "added"])
  }

  /// What the server sends for an account with these bookmarks in one book.
  private func user(bookmarks: [(time: Int, title: String)]) throws -> User {
    let rows = bookmarks.map {
      #"{"libraryItemId": "book", "time": \#($0.time), "title": "\#($0.title)", "createdAt": 1000}"#
    }
    let json = """
      {"mediaProgress": [], "bookmarks": [\(rows.joined(separator: ","))],
       "permissions": {"update": true, "delete": false, "download": true}}
      """
    return try JSONDecoder().decode(User.self, from: Data(json.utf8))
  }
}
