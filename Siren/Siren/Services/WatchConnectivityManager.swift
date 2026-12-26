import API
import Combine
import Foundation
import Logging
import Models
import WatchConnectivity

final class WatchConnectivityManager: NSObject, ObservableObject {
  static let shared = WatchConnectivityManager()

  let listening = WatchListeningReceiver()

  private(set) var session: WCSession?
  var context: [String: Any] = [:]
  var lastQueuedDownloadsRefresh: Date?
  var lastComplicationTransfer: (savedAt: Date, currentTime: Double, rate: Float)?
  var rateTransferTask: Task<Void, Never>?
  private(set) var contextServerID: String?  // SIREN: whose positions `context` has

  private enum Keys {
    static let watchDownloadedBookIDs = "watch_downloaded_book_ids"
    static let watchQueuedBookIDs = "watch_queued_book_ids"
    static let watchEpisodePodcastIDs = "watch_episode_podcast_ids"
  }

  @Published private(set) var watchDownloadedBookIDs: [String] {
    didSet { UserDefaults.standard.set(watchDownloadedBookIDs, forKey: Keys.watchDownloadedBookIDs) }
  }

  @Published private(set) var watchQueuedBookIDs: [String] {
    didSet { UserDefaults.standard.set(watchQueuedBookIDs, forKey: Keys.watchQueuedBookIDs) }
  }

  var watchEpisodePodcastIDs: [String: String] {
    didSet { UserDefaults.standard.set(watchEpisodePodcastIDs, forKey: Keys.watchEpisodePodcastIDs) }
  }

  @Published private(set) var canDownloadToWatch = false

  private override init() {
    watchDownloadedBookIDs = UserDefaults.standard.stringArray(forKey: Keys.watchDownloadedBookIDs) ?? []
    watchQueuedBookIDs = UserDefaults.standard.stringArray(forKey: Keys.watchQueuedBookIDs) ?? []
    watchEpisodePodcastIDs =
      UserDefaults.standard.dictionary(forKey: Keys.watchEpisodePodcastIDs) as? [String: String] ?? [:]
    super.init()

    context["syncedLocalSessions"] = listening.syncedLocalSessions

    if WCSession.isSupported() {
      session = WCSession.default
      session?.delegate = self
      session?.activate()
    }
  }

  func updateContext() {
    // SIREN: the Watch takes the positions as the connection's, so both have to be one sign-in's
    if Audiobookshelf.shared.authentication.server != nil {
      guard let serverID = WatchSignIn.activeServerID else { return }
      let switched = contextServerID != nil && contextServerID != serverID
      if contextServerID != serverID { SirenWatchBookmarks.saveWaiting(for: serverID) }
      contextServerID = serverID
      if switched {
        refreshProgress()
        return
      }
    }

    guard let session, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else {
      return
    }
    context["connection"] = WatchPayload.connection(to: Audiobookshelf.shared.authentication.server)
    context["skipForwardInterval"] = UserPreferences.shared.skipForwardInterval
    context["skipBackwardInterval"] = UserPreferences.shared.skipBackwardInterval
    do {
      try session.updateApplicationContext(context)
    } catch {
      AppLogger.watchConnectivity.error(
        "Failed to sync context to watch: \(error)"
      )
    }
  }

  private func updateWatchDownloadStatus(downloaded: [String], queued: [String]) {
    watchDownloadedBookIDs = downloaded
    watchQueuedBookIDs = queued
  }

  private func updateCanDownloadToWatch() {
    guard let session else { return }
    canDownloadToWatch = session.activationState == .activated && session.isPaired && session.isWatchAppInstalled
  }
}

extension WatchConnectivityManager: WCSessionDelegate {
  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    if let error {
      AppLogger.watchConnectivity.error(
        "Watch session activation failed: \(error)"
      )
    } else {
      AppLogger.watchConnectivity.info(
        "Watch session activated with state: \(activationState.rawValue)"
      )

      Task { @MainActor in
        updateCanDownloadToWatch()
        refreshQueuedWatchDownloads()
      }

      Task {
        if activationState == .activated, Audiobookshelf.shared.authentication.server != nil {
          try? await Task.sleep(nanoseconds: 1_000_000_000)
          syncCachedDataToWatch()
        }
      }
    }
  }

  func sessionWatchStateDidChange(_ session: WCSession) {
    Task { @MainActor in
      updateCanDownloadToWatch()
    }
  }

  func sessionDidBecomeInactive(_ session: WCSession) {
    AppLogger.watchConnectivity.info("Watch session became inactive")
  }

  func sessionDidDeactivate(_ session: WCSession) {
    AppLogger.watchConnectivity.info("Watch session deactivated, reactivating...")
    session.activate()
  }

  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    AppLogger.watchConnectivity.debug("Received message from watch: \(message)")

    guard let command = message["command"] as? String else { return }

    Task { @MainActor in
      switch command {
      case "play":
        if let bookID = message["bookID"] as? String {
          handlePlayCommand(
            bookID: bookID,
            podcastID: message["podcastID"] as? String,
            currentTime: message["currentTime"] as? Double,
            serverID: message["serverID"] as? String  // SIREN
          )
        }
      case "changePlaybackRate":
        if let rate = message["rate"] as? Float {
          PlayerManager.shared.current?.speed.onValueChanged(Double(rate))
        }
      case "reportProgress":  // SIREN: from a Watch app that doesn't wait for an answer
        _ = await listening.handleProgressReport(message)
      default:
        AppLogger.watchConnectivity.warning(
          "Unknown command from watch: \(command)"
        )
      }
    }
  }

  func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
    switch userInfo["command"] as? String {
    case "syncLocalSessions":
      guard let sessionsData = userInfo["sessions"] as? [[String: Any]] else { return }

      AppLogger.watchConnectivity.info("Received \(sessionsData.count) local sessions from watch")

      Task {
        _ = await listening.receiveLocalSessions(sessionsData)
      }

    case "syncDownloadedBooks":
      let bookIDs = userInfo["bookIDs"] as? [String] ?? []
      let queuedBookIDs = userInfo["queuedBookIDs"] as? [String] ?? []

      AppLogger.watchConnectivity.info(
        "Received \(bookIDs.count) downloaded and \(queuedBookIDs.count) queued book IDs from watch"
      )

      Task { @MainActor in
        updateWatchDownloadStatus(downloaded: bookIDs, queued: queuedBookIDs)
        refreshProgress()
      }

    case "addBookmark":
      Task { @MainActor in
        SirenWatchBookmarks.receive(userInfo, activeServerID: WatchSignIn.activeServerID)  // SIREN
      }

    default:
      break
    }
  }

  func session(
    _ session: WCSession,
    didReceiveMessage message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    AppLogger.watchConnectivity.debug("Received message with reply from watch: \(message)")

    guard let command = message["command"] as? String else {
      replyHandler(["error": "Missing command"])
      return
    }

    Task {
      switch command {
      case "startSession":
        await handleStartSession(message, replyHandler: replyHandler)

      case "reportProgress":  // SIREN: after an error, the Watch keeps the listening
        replyHandler(await listening.handleProgressReport(message) ? [:] : ["error": "Progress not saved"])

      case "fetchSectionBooks":
        await handleFetchSectionBooks(message, replyHandler: replyHandler)

      case "syncLocalSessions":
        await handleSyncLocalSessions(message, replyHandler: replyHandler)

      case "sleepTimer":
        handleSleepTimer(message, replyHandler: replyHandler)

      case "fetchBookmarks":
        handleFetchBookmarks(message, replyHandler: replyHandler)

      case "refreshContinueListening":
        refreshContinueListening()
        replyHandler([:])

      default:
        replyHandler(["error": "Unknown command: \(command)"])
      }
    }
  }
}
