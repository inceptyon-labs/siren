import API  // SIREN: WatchLocalSession is there, with the rules for keeping and joining sessions
import Foundation

final class WatchLocalSessionStore {
  static let shared = WatchLocalSessionStore()

  private let sessionsKey = "local_sessions"

  private(set) var sessions: [WatchLocalSession]

  private init() {
    guard let data = UserDefaults.standard.data(forKey: sessionsKey) else {
      self.sessions = []
      return
    }
    guard let sessions = try? JSONDecoder().decode([WatchLocalSession].self, from: data) else {
      // SIREN: keep unsent listening that couldn't be read instead of overwriting it
      UserDefaults.standard.set(data, forKey: sessionsKey + ".unreadable")
      self.sessions = []
      return
    }
    self.sessions = sessions
  }

  // SIREN: each session belongs to one sign-in
  func record(
    bookID: String,
    podcastID: String?,
    serverID: String?,
    currentTime: Double,
    timeListened: Double,
    duration: Double
  ) {
    var updatedSessions = sessions
    updatedSessions.record(
      bookID: bookID,
      podcastID: podcastID,
      serverID: serverID,
      currentTime: currentTime,
      timeListened: timeListened,
      duration: duration
    )
    save(updatedSessions)
  }

  func remove(synced: [String: Double], idleFor interval: TimeInterval) {
    let remaining = sessions.remaining(synced: synced, idleFor: interval)  // SIREN
    guard remaining.count != sessions.count else { return }
    save(remaining)
  }

  private func save(_ sessions: [WatchLocalSession]) {
    self.sessions = sessions
    guard let data = try? JSONEncoder().encode(sessions) else { return }
    UserDefaults.standard.set(data, forKey: sessionsKey)
  }
}
