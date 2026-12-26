import Logging
import Models

/// Downloads what's being played, at once or after enough listening, as the settings ask.
enum AutoDownload {
  private static let userPreferences = UserPreferences.shared
  private static let downloadManager = DownloadManager.shared

  static func startIfNeeded(_ item: (any PlayableItem)?) {
    let mode = userPreferences.autoDownloadBooks

    guard let item, !item.isDownloaded, mode != .off else { return }

    guard mode.isNetworkAllowed else {
      AppLogger.player.debug("Auto-download skipped (mode: \(mode.rawValue))")
      return
    }

    let delay = userPreferences.autoDownloadDelay
    if delay == .none {
      AppLogger.player.info("Auto-download starting (mode: \(mode.rawValue))")
      start(item)
    } else {
      AppLogger.player.info("Auto-download will start after \(delay.displayName) of listening")
    }
  }

  static func startAfterListening(_ item: (any PlayableItem)?, id: String) {
    let mode = userPreferences.autoDownloadBooks
    let delay = userPreferences.autoDownloadDelay

    guard let item,
      !item.isDownloaded,
      mode != .off,
      delay != .none,
      !downloadManager.isDownloading(for: id),
      let session = SessionManager.shared.current
    else { return }

    let listeningSeconds = Int(session.timeListening + session.pendingListeningTime)
    guard listeningSeconds >= delay.rawValue else { return }

    guard mode.isNetworkAllowed else { return }

    AppLogger.player.info("Auto-download starting after \(listeningSeconds)s of listening")
    start(item)
  }

  private static func start(_ item: any PlayableItem) {
    if let localBook = item as? LocalBook {
      try? localBook.download()
    } else if let episode = item as? LocalEpisode {
      downloadManager.startDownload(episode)
    }
  }
}
