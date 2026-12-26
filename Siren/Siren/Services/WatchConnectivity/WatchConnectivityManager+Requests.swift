import API
import Foundation
import Logging
import Models

/// Answers what the Watch asks for.
extension WatchConnectivityManager {
  func handleStartSession(
    _ message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) async {
    guard let bookID = message["bookID"] as? String else {
      replyHandler(["error": "Missing bookID"])
      return
    }

    // SIREN
    guard WatchSignIn.belongsToActive(message) else {
      replyHandler(["error": "Another profile is active"])
      return
    }

    let podcastID = message["podcastID"] as? String
    let forDownload = message["forDownload"] as? Bool ?? false
    if forDownload, let podcastID {
      watchEpisodePodcastIDs[bookID] = podcastID
    }

    do {
      replyHandler(try await WatchSessionPayload.make(bookID: bookID, podcastID: podcastID, forDownload: forDownload))
    } catch {
      AppLogger.watchConnectivity.error("Failed to start session: \(error)")
      replyHandler(["error": error.localizedDescription])
    }
  }

  func handleFetchSectionBooks(
    _ message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) async {
    guard let sectionID = message["sectionID"] as? String else {
      replyHandler(["error": "Missing sectionID"])
      return
    }

    let serverID = WatchSignIn.activeServerID
    do {
      let personalized: Personalized
      if let cached = Audiobookshelf.shared.libraries.getCachedPersonalized() {
        personalized = cached
      } else {
        personalized = try await Audiobookshelf.shared.libraries.fetchPersonalized()
        guard let serverID, WatchSignIn.activeServerID == serverID else {
          replyHandler(["error": "Another profile is active"])
          return
        }
      }

      switch personalized.sections.first(where: { $0.id == sectionID })?.entities {
      case .books(let books):
        replyHandler(["books": books.map(WatchPayload.bookItem)])
      case .episodes(let podcasts):
        replyHandler(["books": WatchPayload.episodeItems(podcasts)])
      case .podcasts(let podcasts):
        replyHandler(["podcasts": podcasts.map(WatchPayload.podcastItem)])
      default:
        replyHandler(["error": "Section not found"])
      }
    } catch {
      AppLogger.watchConnectivity.error("Failed to fetch section books: \(error)")
      replyHandler(["error": error.localizedDescription])
    }
  }

  func handleSyncLocalSessions(
    _ message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) async {
    guard let sessionsData = message["sessions"] as? [[String: Any]] else {
      replyHandler(["error": "Missing sessions"])
      return
    }
    if await listening.receiveLocalSessions(sessionsData) {
      replyHandler(["success": true])
    } else {
      replyHandler(["error": "Failed to sync local sessions"])
    }
  }

  func handleSleepTimer(
    _ message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    guard let timer = PlayerManager.shared.current?.timer as? TimerPickerSheetViewModel, !timer.current.isAlarm else {
      replyHandler(["error": "Sleep timer unavailable"])
      return
    }

    switch message["action"] as? String {
    case "preset":
      if let minutes = message["value"] as? Int {
        timer.completedAlert = nil
        timer.onQuickTimerSelected(minutes)
      }
    case "chapter":
      if let count = message["value"] as? Int {
        timer.completedAlert = nil
        timer.onChaptersChanged(count)
        timer.onStartTimerTapped()
      }
    case "cancel":
      timer.onOffSelected()
    default:
      break
    }

    var reply: [String: Any] = [
      "chapterEstimates": (1...max(1, timer.maxRemainingChapters)).compactMap {
        timer.calculateChapterDuration(for: $0)
      }
    ]
    switch timer.current {
    case .preset(let remaining), .custom(let remaining):
      reply["remaining"] = remaining
    case .chapters(let count):
      reply["remaining"] = timer.calculateChapterDuration(for: count)
    case .atTime, .duration, .none:
      break
    }
    replyHandler(reply)
  }

  func handleFetchBookmarks(
    _ message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    guard let bookID = message["bookID"] as? String else {
      replyHandler(["error": "Missing bookID"])
      return
    }
    // SIREN
    guard WatchSignIn.belongsToActive(message) else {
      replyHandler(["error": "Another profile is active"])
      return
    }

    do {
      let bookmarks = try Bookmark.fetch(bookID: bookID)
      replyHandler(["bookmarks": bookmarks.map { ["time": $0.time, "title": $0.title] as [String: Any] }])
    } catch {
      AppLogger.watchConnectivity.error("Failed to fetch bookmarks for watch: \(error)")
      replyHandler(["error": error.localizedDescription])
    }
  }

  func handlePlayCommand(bookID: String, podcastID: String?, currentTime: Double? = nil, serverID: String?) {
    Task { @MainActor in
      do {
        if let podcastID {
          await PlayerManager.shared.open(episodeID: bookID, podcastID: podcastID)
        } else if let book = try LocalBook.fetch(bookID: bookID) {
          PlayerManager.shared.setCurrent(book)
        } else {
          AppLogger.watchConnectivity.info("Book not found locally, fetching from server...")
          let session = try await Audiobookshelf.shared.sessions.start(
            itemID: bookID,
            forceTranscode: false,
            timeout: 30
          )

          if case .book(let book) = session.libraryItem {
            PlayerManager.shared.setCurrent(book)
          }
        }

        guard let current = PlayerManager.shared.current, current.id == bookID else { return }

        // SIREN: another profile's place isn't this one's
        if let currentTime, WatchListening.belongs(serverID, to: WatchSignIn.activeServerID),
          let player = current as? BookPlayerModel
        {
          player.seekToTime(currentTime)
        }
        current.onPlayTapped()
        PlayerManager.shared.showFullPlayer()
      } catch {
        AppLogger.watchConnectivity.error(
          "Failed to handle play command: \(error)"
        )
      }
    }
  }
}
