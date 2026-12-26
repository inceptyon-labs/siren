import API
import Foundation
import OSLog
import WatchConnectivity

/// Reports listening to the iPhone, which sends it to the server, and keeps what the iPhone hasn't confirmed.
extension WatchConnectivityManager {
  func reportProgress(
    bookID: String,
    podcastID: String?,
    sessionID: String?,
    serverID: String?,
    currentTime: Double,
    timeListened: Double,
    duration: Double
  ) {
    positions.recordLocalProgress(bookID: bookID, currentTime: currentTime, serverID: serverID)

    guard let session, session.isReachable, let sessionID, !sessionID.isEmpty, serverID == positions.signInID else {
      recordLocalSession(
        bookID: bookID,
        podcastID: podcastID,
        serverID: serverID,
        currentTime: currentTime,
        timeListened: timeListened,
        duration: duration
      )
      return
    }

    var message: [String: Any] = [
      "command": "reportProgress",
      "bookID": bookID,
      "sessionID": sessionID,
      "currentTime": currentTime,
      "timeListened": timeListened,
      "duration": duration,
      "updatedAt": Date().timeIntervalSince1970,  // SIREN: so the phone can tell which is newer
    ]
    message["serverID"] = serverID  // SIREN

    let keepOnWatch: () -> Void = {
      Task { @MainActor in
        self.recordLocalSession(
          bookID: bookID,
          podcastID: podcastID,
          serverID: serverID,
          // SIREN: playback may have moved on while the iPhone was answering
          currentTime: self.positions.position(of: bookID, for: serverID) ?? currentTime,
          timeListened: timeListened,
          duration: duration
        )
      }
    }

    // SIREN: an iPhone on another profile, or one that can't reach the server, answers with an error
    session.sendMessage(
      message,
      replyHandler: { response in
        if response["error"] != nil { keepOnWatch() }
      },
      errorHandler: { _ in keepOnWatch() }
    )
  }

  private func recordLocalSession(
    bookID: String,
    podcastID: String?,
    serverID: String?,
    currentTime: Double,
    timeListened: Double,
    duration: Double
  ) {
    if let session, session.activationState == .activated {
      pruneSyncedLocalSessions(session.receivedApplicationContext)
    }

    WatchLocalSessionStore.shared.record(
      bookID: bookID,
      podcastID: podcastID,
      serverID: serverID,
      currentTime: currentTime,
      timeListened: timeListened,
      duration: duration
    )

    flushLocalSessions()
  }

  func flushLocalSessions() {
    guard let session, session.activationState == .activated else { return }

    let localSessions = WatchLocalSessionStore.shared.sessions
    guard !localSessions.isEmpty else { return }

    let payload = localSessions.map { Self.payload(of: $0) }

    let message: [String: Any] = [
      "command": "syncLocalSessions",
      "sessions": payload,
    ]

    AppLogger.watchConnectivity.info("Flushing \(localSessions.count) local sessions to iPhone")

    for transfer in session.outstandingUserInfoTransfers
    where transfer.userInfo["command"] as? String == "syncLocalSessions" {
      transfer.cancel()
    }
    session.transferUserInfo(message)

    guard session.isReachable else { return }

    session.sendMessage(
      message,
      replyHandler: { response in
        if let error = response["error"] as? String {
          AppLogger.watchConnectivity.error("Failed to sync local sessions: \(error)")
        }
      },
      errorHandler: { error in
        AppLogger.watchConnectivity.error("Failed to send local sessions: \(error)")
      }
    )
  }

  func pruneSyncedLocalSessions(_ context: [String: Any]) {
    guard let synced = context["syncedLocalSessions"] as? [String: Double] else { return }
    WatchLocalSessionStore.shared.remove(synced: synced, idleFor: 3600)
  }

  private static func payload(of localSession: WatchLocalSession) -> [String: Any] {
    var dict: [String: Any] = [
      "id": localSession.id,
      "bookID": localSession.bookID,
      "duration": localSession.duration,
      "startTime": localSession.startTime,
      "currentTime": localSession.currentTime,
      "timeListening": localSession.timeListening,
      "startedAt": localSession.startedAt.timeIntervalSince1970,
      "updatedAt": localSession.updatedAt.timeIntervalSince1970,
    ]
    dict["podcastID"] = localSession.podcastID
    dict["serverID"] = localSession.serverID  // SIREN
    return dict
  }
}
