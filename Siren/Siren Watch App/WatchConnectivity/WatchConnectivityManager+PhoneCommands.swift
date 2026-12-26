import Foundation
import OSLog
import WatchConnectivity

/// Controls the player on the iPhone, and asks it for bookmarks and lists of books.
extension WatchConnectivityManager {
  func changePlaybackRate(_ rate: Float) {
    guard let session = session, session.isReachable else {
      AppLogger.watchConnectivity.warning("Cannot change playback rate - session not reachable")
      return
    }

    let message: [String: Any] = [
      "command": "changePlaybackRate",
      "rate": rate,
    ]
    session.sendMessage(message, replyHandler: nil) { error in
      AppLogger.watchConnectivity.error("Failed to send playback rate command to iOS: \(error)")
    }
  }

  func sendSleepTimerCommand(action: String, value: Int? = nil) async -> PhoneSleepTimer? {
    guard let session, session.isReachable else {
      AppLogger.watchConnectivity.warning("Cannot send sleep timer command - session not reachable")
      return nil
    }

    var message: [String: Any] = [
      "command": "sleepTimer",
      "action": action,
    ]
    message["value"] = value

    return await withCheckedContinuation { continuation in
      session.sendMessage(
        message,
        replyHandler: { response in
          continuation.resume(returning: PhoneSleepTimer(dictionary: response))
        },
        errorHandler: { error in
          AppLogger.watchConnectivity.error("Failed to send sleep timer command: \(error)")
          continuation.resume(returning: nil)
        }
      )
    }
  }

  func sendBookmark(bookID: String, title: String, time: Int, serverID: String?) {  // SIREN: serverID
    guard let session, session.activationState == .activated else {
      AppLogger.watchConnectivity.warning("Cannot send bookmark - session not activated")
      return
    }

    var userInfo: [String: Any] = [
      "command": "addBookmark",
      "bookID": bookID,
      "title": title,
      "time": time,
    ]
    userInfo["serverID"] = serverID  // SIREN
    session.transferUserInfo(userInfo)
  }

  func bookmarkTimesInFlight(bookID: String) -> Set<Int> {
    guard let session else { return [] }

    return Set(
      session.outstandingUserInfoTransfers
        .filter { $0.userInfo["command"] as? String == "addBookmark" && $0.userInfo["bookID"] as? String == bookID }
        .compactMap { $0.userInfo["time"] as? Int }
    )
  }

  func fetchBookmarks(bookID: String, serverID: String?) async -> [WatchBookmark]? {
    guard let session, session.isReachable else {
      AppLogger.watchConnectivity.warning("Cannot fetch bookmarks - session not reachable")
      return nil
    }

    return await withCheckedContinuation { continuation in
      var message: [String: Any] = [
        "command": "fetchBookmarks",
        "bookID": bookID,
      ]
      message["serverID"] = serverID  // SIREN
      session.sendMessage(
        message,
        replyHandler: { response in
          let bookmarks = (response["bookmarks"] as? [[String: Any]])?.compactMap { WatchBookmark(dictionary: $0) }
          continuation.resume(returning: bookmarks)
        },
        errorHandler: { error in
          AppLogger.watchConnectivity.error("Failed to fetch bookmarks: \(error)")
          continuation.resume(returning: nil)
        }
      )
    }
  }

  func playOnPhone(_ book: WatchBook, currentTime: Double, serverID: String?) {
    guard let session, session.isReachable else {
      AppLogger.watchConnectivity.warning("Cannot play on iPhone - session not reachable")
      return
    }

    var message: [String: Any] = [
      "command": "play",
      "bookID": book.id,
      "currentTime": currentTime,
    ]
    message["podcastID"] = book.podcastID
    message["serverID"] = serverID  // SIREN
    session.sendMessage(message, replyHandler: nil) { error in
      AppLogger.watchConnectivity.error("Failed to send play command to iOS: \(error)")
    }
  }

  func refreshContinueListening() async {
    guard let session = session, session.isReachable else {
      AppLogger.watchConnectivity.warning("Cannot refresh - session not reachable")
      return
    }

    await withCheckedContinuation { continuation in
      let message: [String: Any] = ["command": "refreshContinueListening"]
      session.sendMessage(
        message,
        replyHandler: { _ in
          continuation.resume()
        }
      ) { error in
        AppLogger.watchConnectivity.error("Failed to refresh continue listening: \(error)")
        continuation.resume()
      }
    }
  }

  func fetchSection(sectionID: String) async -> (books: [WatchBook], podcasts: [WatchPodcast])? {
    guard let session = session, session.isReachable else {
      AppLogger.watchConnectivity.warning("Cannot fetch section - session not reachable")
      return nil
    }

    return await withCheckedContinuation { continuation in
      let message: [String: Any] = [
        "command": "fetchSectionBooks",
        "sectionID": sectionID,
      ]
      session.sendMessage(
        message,
        replyHandler: { response in
          if let error = response["error"] as? String {
            AppLogger.watchConnectivity.error("Failed to fetch section books: \(error)")
            continuation.resume(returning: nil)
            return
          }
          let booksData = response["books"] as? [[String: Any]]
          let podcastsData = response["podcasts"] as? [[String: Any]]
          guard booksData != nil || podcastsData != nil else {
            continuation.resume(returning: nil)
            return
          }
          let books = booksData?.compactMap { WatchBook(dictionary: $0) } ?? []
          let podcasts = podcastsData?.compactMap { WatchPodcast(dictionary: $0) } ?? []
          continuation.resume(returning: (books, podcasts))
        },
        errorHandler: { error in
          AppLogger.watchConnectivity.error("fetchSectionBooks error: \(error)")
          continuation.resume(returning: nil)
        }
      )
    }
  }
}
