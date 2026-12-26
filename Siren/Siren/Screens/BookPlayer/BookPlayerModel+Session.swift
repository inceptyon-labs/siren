import Foundation
import Logging
import Models

extension BookPlayerModel {
  func setupSession(forceTranscode: Bool) async throws {
    item = try await sessionManager.ensureSession(
      itemID: podcastID ?? id,
      episodeID: episodeID,
      item: item,
      mediaProgress: mediaProgress,
      forceTranscode: forceTranscode
    )

    if let pendingSeekTime {
      moveProgress(to: pendingSeekTime)
      self.pendingSeekTime = nil
      AppLogger.player.info("Using pending seek time: \(pendingSeekTime)s")
    }
  }

  func syncSessionProgress() {
    guard sessionManager.current != nil, chapters?.isShuffled != true else { return }

    Task {
      do {
        try await sessionManager.syncProgress(currentTime: mediaProgress.currentTime)
      } catch {
        AppLogger.player.error("Failed to sync session progress: \(error)")
      }
    }
  }

  func closeSession() {
    // SIREN: take the session now; callers clear the manager's session before this task runs
    let session = sessionManager.current
    Task {
      let isDownloaded = item?.isDownloaded ?? false
      try? await sessionManager.closeSession(isDownloaded: isDownloaded, session: session)
    }
  }
}
