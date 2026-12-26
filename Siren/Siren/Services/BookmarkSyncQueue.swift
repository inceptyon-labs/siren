import API
import Foundation
import Logging
import Models
import SwiftData

final class BookmarkSyncQueue {
  static let shared = BookmarkSyncQueue()

  private var task: Task<Void, Never>?

  private init() {}

  // Deletes that haven't reached the server, kept per sign-in so they can be retried and
  // so the next pull doesn't bring the bookmark back
  private static let pendingDeletesKey = "siren.pendingBookmarkDeletes"

  var pendingDeletes: Set<String> {
    get {
      let storage = Audiobookshelf.shared.authentication.server?.storage
      return Set(storage?.stringArray(forKey: Self.pendingDeletesKey) ?? [])
    }
    set {
      Audiobookshelf.shared.authentication.server?.storage.set(newValue.sorted(), forKey: Self.pendingDeletesKey)
    }
  }

  // A request can answer after a switch to another account. Nothing more is sent or saved then;
  // what's left waits until its own account is active again.
  private var activeServerID: String? { Audiobookshelf.shared.authentication.server?.id }

  func syncPending() {
    guard task == nil else {
      AppLogger.player.info("Bookmark sync already in progress")
      return
    }

    let serverID = activeServerID
    task = Task {
      defer { task = nil }

      await retryPendingDeletes(for: serverID)
      guard activeServerID == serverID else { return }

      do {
        var pendingBookmarks = try Bookmark.fetchAll()
        pendingBookmarks = pendingBookmarks.filter { [.pending, .failed].contains($0.status) }

        guard !pendingBookmarks.isEmpty else {
          AppLogger.player.info("No pending bookmarks to sync")
          return
        }

        AppLogger.player.info("Syncing \(pendingBookmarks.count) pending bookmark(s)")

        for bookmark in pendingBookmarks {
          await sync(bookmark, for: serverID, retrying: true)
        }

        AppLogger.player.info("Bookmark sync completed")
      } catch {
        AppLogger.player.error("Failed to fetch pending bookmarks: \(error)")
      }
    }
  }

  /// Sends a bookmark. A retry may be an edit the server already has a copy of, so it updates
  /// first and creates only when the server has none.
  private func sync(_ bookmark: Bookmark, for serverID: String?, retrying: Bool = false) async {
    guard activeServerID == serverID else { return }
    let bookID = bookmark.bookID
    let title = bookmark.title
    let time = bookmark.time

    do {
      let createdBookmark: User.Bookmark
      if retrying {
        createdBookmark = try await updateOrCreate(bookmark, for: serverID)
      } else {
        createdBookmark = try await Audiobookshelf.shared.bookmarks.create(bookID: bookID, title: title, time: time)
      }

      guard activeServerID == serverID else { return }
      bookmark.status = .synced
      bookmark.createdAt = Date(
        timeIntervalSince1970: TimeInterval(createdBookmark.createdAt / 1000)
      )
      logFailedSave(to: AppLogger.player) { try bookmark.save() }

      // A bookmark's title is the person's own note, so no log line here has it
      AppLogger.player.info("Successfully synced bookmark at \(time)s in \(bookID)")
    } catch {
      guard activeServerID == serverID else { return }
      bookmark.status = .failed
      try? bookmark.save()

      AppLogger.player.error("Failed to sync bookmark at \(time)s in \(bookID): \(error)")
    }
  }

  func create(
    bookID: String,
    title: String,
    time: Int
  ) async throws -> Bookmark {
    let bookmark = Bookmark(
      bookID: bookID,
      time: time,
      title: title,
      createdAt: Date(),
      status: .pending
    )

    try bookmark.save()

    let serverID = activeServerID
    Task { @MainActor in
      await sync(bookmark, for: serverID)
    }

    return bookmark
  }

  func update(
    bookmark: Bookmark,
    newTitle: String
  ) async throws {
    let bookID = bookmark.bookID
    let time = bookmark.time
    let createdAt = bookmark.createdAt

    bookmark.title = newTitle
    bookmark.status = .pending
    try bookmark.save()

    let serverID = activeServerID
    Task { @MainActor in
      guard activeServerID == serverID else { return }
      do {
        let apiBookmark = User.Bookmark(
          bookID: bookID,
          time: Double(time),
          title: newTitle,
          createdAt: Int64(createdAt.timeIntervalSince1970 * 1000)
        )

        _ = try await Audiobookshelf.shared.bookmarks.update(bookmark: apiBookmark)

        bookmark.status = .synced
        logFailedSave(to: AppLogger.player) { try bookmark.save() }

        AppLogger.player.info("Successfully updated bookmark at \(time)s in \(bookID)")
      } catch {
        bookmark.status = .failed
        try? bookmark.save()

        AppLogger.player.error("Failed to update bookmark: \(error)")
      }
    }
  }

  func delete(_ bookmark: Bookmark) async throws {
    let bookID = bookmark.bookID
    let time = bookmark.time
    let key = Bookmark.pendingKey(bookID: bookID, time: time)

    try bookmark.delete()
    pendingDeletes.insert(key)

    let serverID = activeServerID
    Task { @MainActor in
      guard activeServerID == serverID else { return }
      do {
        try await Audiobookshelf.shared.bookmarks.delete(bookID: bookID, time: time)
        guard activeServerID == serverID else { return }
        pendingDeletes.remove(key)
        AppLogger.player.info("Successfully deleted bookmark from server at \(time)s in \(bookID)")
      } catch {
        AppLogger.player.error("Failed to delete bookmark from server, will retry: \(error)")
      }
    }
  }

  private func updateOrCreate(_ bookmark: Bookmark, for serverID: String?) async throws -> User.Bookmark {
    let apiBookmark = User.Bookmark(
      bookID: bookmark.bookID,
      time: Double(bookmark.time),
      title: bookmark.title,
      createdAt: Int64(bookmark.createdAt.timeIntervalSince1970 * 1000)
    )
    do {
      return try await Audiobookshelf.shared.bookmarks.update(bookmark: apiBookmark)
    } catch NetworkError.httpError(let statusCode, _) where statusCode == 404 {
      guard activeServerID == serverID else { throw CancellationError() }
      return try await Audiobookshelf.shared.bookmarks.create(
        bookID: bookmark.bookID,
        title: bookmark.title,
        time: bookmark.time
      )
    }
  }

  private func retryPendingDeletes(for serverID: String?) async {
    for key in pendingDeletes {
      guard activeServerID == serverID else { return }
      let parts = key.split(separator: "|", maxSplits: 1)
      guard parts.count == 2, let time = Int(parts[1]) else {
        pendingDeletes.remove(key)
        continue
      }
      do {
        try await Audiobookshelf.shared.bookmarks.delete(bookID: String(parts[0]), time: time)
        guard activeServerID == serverID else { return }
        pendingDeletes.remove(key)
      } catch NetworkError.httpError(let statusCode, _) where statusCode == 404 {
        guard activeServerID == serverID else { return }
        pendingDeletes.remove(key)  // already gone on the server
      } catch {
        AppLogger.player.error("Failed to delete bookmark from server: \(error)")
      }
    }
  }
}
