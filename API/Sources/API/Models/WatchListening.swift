import Foundation

// SIREN: whose listening is whose, for the Watch app and the iPhone app that sends it to the server

public enum WatchListening {
  /// Whether the iPhone may save listening that came from the Watch for this sign-in. Versions that
  /// didn't say whose it was send nil, which goes to the active one.
  public static func belongs(_ serverID: String?, to active: String?) -> Bool {
    guard let active else { return false }
    return serverID == nil || serverID == active
  }

  /// The sign-in a book played on the Watch counts for: the active one, or, for a download from a
  /// server the active one isn't on, the one that downloaded it.
  /// - Parameter addresses: the addresses of each sign-in's server.
  public static func listener(
    active: String?,
    downloadedBy: String?,
    addresses: [String: [String]]
  ) -> String? {
    guard let active, let downloadedBy,
      let here = addresses[active], let there = addresses[downloadedBy],
      Set(here).isDisjoint(with: there)
    else { return active ?? downloadedBy }
    return downloadedBy
  }
}

/// Listening on the Watch that reaches the server through the iPhone. The Watch keeps one for each
/// book and sign-in until the iPhone confirms it.
public struct WatchLocalSession: Codable, Equatable, Sendable {
  public let id: String
  public let bookID: String
  public let podcastID: String?
  /// The sign-in that listened. Nil in sessions stored before the Watch kept track of it.
  public let serverID: String?
  public let duration: Double
  public let startTime: Double
  public var currentTime: Double
  public var timeListening: Double
  public let startedAt: Date
  public var updatedAt: Date
}

extension [WatchLocalSession] {
  /// Adds a listen to the session of the same book and sign-in, or starts one.
  public mutating func record(
    bookID: String,
    podcastID: String?,
    serverID: String?,
    currentTime: Double,
    timeListened: Double,
    duration: Double,
    now: Date = Date()
  ) {
    if let index = firstIndex(where: { $0.bookID == bookID && $0.serverID == serverID }) {
      self[index].currentTime = currentTime
      self[index].timeListening += timeListened
      self[index].updatedAt = now
    } else {
      append(
        WatchLocalSession(
          id: UUID().uuidString,
          bookID: bookID,
          podcastID: podcastID,
          serverID: serverID,
          duration: duration,
          startTime: Swift.max(0, currentTime - timeListened),
          currentTime: currentTime,
          timeListening: timeListened,
          startedAt: now.addingTimeInterval(-timeListened),
          updatedAt: now
        )
      )
    }
  }

  /// The sessions to keep: those the iPhone hasn't confirmed as they are now, and those listened to
  /// in the last `interval`, which the next listen adds to.
  /// - Parameter synced: when each session the iPhone confirmed was last updated.
  public func remaining(synced: [String: Double], idleFor interval: TimeInterval, now: Date = Date()) -> Self {
    filter { session in
      guard let syncedUpdatedAt = synced[session.id] else { return true }
      return session.updatedAt.timeIntervalSince1970 > syncedUpdatedAt
        || now.timeIntervalSince(session.updatedAt) <= interval
    }
  }
}

/// Where one sign-in is in each book, as far as the Watch knows.
public struct WatchPositions: Codable, Equatable, Sendable {
  public var times: [String: Double]
  public var updatedAt: [String: Double]

  public init(times: [String: Double] = [:], updatedAt: [String: Double] = [:]) {
    self.times = times
    self.updatedAt = updatedAt
  }
}

extension [String: WatchPositions] {
  /// Puts the positions of the sign-in being left away, and returns those of the one taking over:
  /// its own from the last time it was active, or none.
  public mutating func exchange(
    _ positions: WatchPositions,
    of previous: String,
    for next: String
  ) -> WatchPositions {
    self[previous] = positions
    return removeValue(forKey: next) ?? WatchPositions()
  }
}
