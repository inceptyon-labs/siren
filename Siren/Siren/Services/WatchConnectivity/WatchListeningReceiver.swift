import API
import Foundation
import Logging
import Models
import WatchConnectivity

/// Saves listening done on the Watch for the sign-in it belongs to, and posts it to the server.
final class WatchListeningReceiver {
  private static let syncedLocalSessionsKey = "synced_local_sessions"

  private var pendingLocalSessions: [String: [String: Any]] = [:]
  private var localSessionSyncTask: Task<Bool, Never>?

  /// When each session the server has was last updated.
  private(set) var syncedLocalSessions: [String: Double] {
    didSet { UserDefaults.standard.set(syncedLocalSessions, forKey: Self.syncedLocalSessionsKey) }
  }

  init() {
    syncedLocalSessions =
      UserDefaults.standard.dictionary(forKey: Self.syncedLocalSessionsKey) as? [String: Double] ?? [:]
  }

  func receiveLocalSessions(_ sessionsData: [[String: Any]]) async -> Bool {
    let sessionIDs = Set(sessionsData.compactMap { $0["id"] as? String })
    syncedLocalSessions = syncedLocalSessions.filter { sessionIDs.contains($0.key) }

    for dict in sessionsData {
      guard let id = dict["id"] as? String,
        let bookID = dict["bookID"] as? String,
        let duration = dict["duration"] as? Double,
        let currentTime = dict["currentTime"] as? Double,
        let updatedAt = dict["updatedAt"] as? Double,
        WatchSignIn.belongsToActive(dict),  // SIREN
        updatedAt > syncedLocalSessions[id, default: 0],
        updatedAt > (pendingLocalSessions[id]?["updatedAt"] as? Double ?? 0)
      else { continue }

      savePosition(
        bookID: bookID,
        currentTime: currentTime,
        duration: duration,
        listenedAt: Date(timeIntervalSince1970: updatedAt)
      )

      // SIREN: one sent without a sign-in is posted only for the one it was just saved to
      var dict = dict
      dict["serverID"] = WatchSignIn.activeServerID
      pendingLocalSessions[id] = dict
    }

    if localSessionSyncTask == nil, !pendingLocalSessions.isEmpty {
      localSessionSyncTask = Task { await drainLocalSessions() }
    }

    return await localSessionSyncTask?.value ?? true
  }

  private func drainLocalSessions() async -> Bool {
    var attempts = 0
    while WCSession.default.hasContentPending, attempts < 10 {
      try? await Task.sleep(for: .seconds(1))
      attempts += 1
    }

    var succeeded = true
    while !pendingLocalSessions.isEmpty {
      let sessionsData = pendingLocalSessions.values.filter { dict in
        guard let id = dict["id"] as? String, let updatedAt = dict["updatedAt"] as? Double else { return false }
        return updatedAt > syncedLocalSessions[id, default: 0] && WatchSignIn.belongsToActive(dict)  // SIREN
      }
      pendingLocalSessions.removeAll()

      let posted = await postLocalSessions(sessionsData)
      if !posted {
        succeeded = false
      }
    }

    localSessionSyncTask = nil
    WatchConnectivityManager.shared.confirmLocalSessions(syncedLocalSessions)
    return succeeded
  }

  private func postLocalSessions(_ sessionsData: [[String: Any]]) async -> Bool {
    var sessionSyncs: [SessionSync] = []
    var syncedUpdatedAt: [String: Double] = [:]

    for dict in sessionsData {
      guard let sessionSync = sessionSync(from: dict), let updatedAt = dict["updatedAt"] as? Double else { continue }
      sessionSyncs.append(sessionSync)
      syncedUpdatedAt[sessionSync.id] = updatedAt
    }

    guard !sessionSyncs.isEmpty else { return true }

    do {
      try await Audiobookshelf.shared.sessions.syncLocalSessions(sessionSyncs)
      syncedLocalSessions.merge(syncedUpdatedAt) { max($0, $1) }
      AppLogger.watchConnectivity.info("Synced \(sessionSyncs.count) watch local sessions")
      return true
    } catch {
      AppLogger.watchConnectivity.error("Failed to sync watch local sessions: \(error)")
      return false
    }
  }

  private func sessionSync(from dict: [String: Any]) -> SessionSync? {
    guard let id = dict["id"] as? String,
      let bookID = dict["bookID"] as? String,
      let duration = dict["duration"] as? Double,
      let startTime = dict["startTime"] as? Double,
      let currentTime = dict["currentTime"] as? Double,
      let timeListening = dict["timeListening"] as? Double,
      let startedAt = dict["startedAt"] as? Double,
      let updatedAt = dict["updatedAt"] as? Double
    else { return nil }

    let podcastID = dict["podcastID"] as? String

    return SessionSync(
      id: id,
      libraryItemId: podcastID ?? bookID,
      episodeId: podcastID == nil ? nil : bookID,
      mediaType: podcastID == nil ? "book" : "podcast",
      duration: duration,
      startTime: startTime,
      currentTime: currentTime,
      timeListening: timeListening,
      startedAt: Int(startedAt * 1000),
      updatedAt: Int(updatedAt * 1000),
      deviceInfo: SessionSync.DeviceInfo(
        deviceID: Self.watchDeviceID,
        clientName: "Siren Watch",  // SIREN: Siren name
        model: nil
      )
    )
  }

  // SIREN: whether the listening was saved for the sign-in it belongs to and reached the server
  func handleProgressReport(_ message: [String: Any]) async -> Bool {
    guard WatchSignIn.belongsToActive(message),
      let bookID = message["bookID"] as? String,
      let sessionID = message["sessionID"] as? String,
      let currentTime = message["currentTime"] as? Double,
      let timeListened = message["timeListened"] as? Double,
      let duration = message["duration"] as? Double
    else { return false }

    do {
      let reportedAt = (message["updatedAt"] as? Double).map(Date.init(timeIntervalSince1970:)) ?? Date()
      savePosition(bookID: bookID, currentTime: currentTime, duration: duration, listenedAt: reportedAt)

      try await Audiobookshelf.shared.sessions.sync(
        sessionID,
        timeListened: timeListened,
        currentTime: currentTime
      )

      AppLogger.watchConnectivity.debug("Synced watch progress: \(currentTime)s")
      return true
    } catch {
      AppLogger.watchConnectivity.error("Failed to sync watch progress: \(error)")
      return false
    }
  }

  // SIREN: a report that arrives after newer listening on the phone doesn't move it back
  private func savePosition(bookID: String, currentTime: Double, duration: Double, listenedAt: Date) {
    let local = try? MediaProgress.fetch(bookID: bookID)
    guard local.map({ listenedAt > $0.lastUpdate }) ?? true else { return }

    let safeDuration = max(duration, 1)
    logFailedSave(to: AppLogger.watchConnectivity) {  // SIREN
      try MediaProgress.updateProgress(
        for: bookID,
        currentTime: currentTime,
        duration: safeDuration,
        progress: min(1, max(0, currentTime / safeDuration)),
        lastUpdate: listenedAt
      )
    }
  }

  private static var watchDeviceID: String {
    SessionService.deviceID + "-watch"
  }
}
