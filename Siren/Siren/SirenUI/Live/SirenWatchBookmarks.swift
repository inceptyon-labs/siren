import API
import Foundation
import Logging
import Models

/// Saves bookmarks made on the Watch for the profile that made them. The Watch sends each one only
/// once, so one that arrives while another profile is active waits here until its own is back.
@MainActor
enum SirenWatchBookmarks {
  private static let waitingKey = "siren.waitingWatchBookmarks"

  static func receive(_ bookmark: [String: Any], activeServerID: String?) {
    let serverID = bookmark["serverID"] as? String ?? activeServerID
    if let serverID, serverID == activeServerID {
      save(bookmark)
    } else if let serverID, let server = Audiobookshelf.shared.authentication.servers[serverID] {
      let waiting = server.storage.array(forKey: waitingKey) ?? []
      server.storage.set(waiting + [bookmark], forKey: waitingKey)
    } else {
      AppLogger.watchConnectivity.error("Dropped a watch bookmark: its sign-in is no longer on this iPhone")
    }
  }

  /// Saves the bookmarks that waited for this profile.
  static func saveWaiting(for serverID: String) {
    guard let storage = Audiobookshelf.shared.authentication.servers[serverID]?.storage,
      let waiting = storage.array(forKey: waitingKey) as? [[String: Any]]
    else { return }
    storage.removeObject(forKey: waitingKey)
    waiting.forEach(save)
  }

  private static func save(_ bookmark: [String: Any]) {
    guard let bookID = bookmark["bookID"] as? String,
      let title = bookmark["title"] as? String,
      let time = bookmark["time"] as? Int
    else { return }

    guard (try? Bookmark.fetch(bookID: bookID, time: time)) == nil else { return }
    Task {
      do {
        _ = try await BookmarkSyncQueue.shared.create(bookID: bookID, title: title, time: time)
      } catch {
        AppLogger.watchConnectivity.error("Failed to save watch bookmark: \(error)")
      }
    }
  }
}
