import API
import Foundation
import Logging
import Models
import ReadiumNavigator
import ReadiumShared

extension EbookReaderViewModel {
  func updateProgress() {
    guard let navigator = navigator else { return }
    if let progression = navigator.currentLocation?.locations.totalProgression {
      progress = progression
    }
    if let current = navigator.currentLocation?.locations.position, !positions.isEmpty {
      page = (current: current, total: positions.count)
    } else {
      page = nil
    }
  }

  private var minimumSecondsBetweenProgressSyncs: TimeInterval {
    readAlong?.status == .following || isFollowingMediaOverlay ? 15 : 1
  }

  func syncProgressToServer(_ progress: Double) {
    guard let bookID else { return }

    var location = navigator?.currentLocation
    location?.locations.totalProgression = nil

    let ebookLocation = try? location?.jsonString()

    logFailedSave(to: AppLogger.viewModel) {  // SIREN
      try MediaProgress.updateEbookProgress(for: bookID, ebookProgress: progress, ebookLocation: ebookLocation)
    }

    let now = Date()
    if let lastUpdate = lastProgressUpdate,
      now.timeIntervalSince(lastUpdate) < minimumSecondsBetweenProgressSyncs
    {
      hasUnsyncedProgress = true
      return
    }

    lastProgressUpdate = now
    hasUnsyncedProgress = false

    Task {
      do {
        try await audiobookshelf.progress.update(
          bookID: bookID,
          ebookProgress: progress,
          ebookLocation: ebookLocation
        )
        AppLogger.viewModel.debug("Synced ebook progress: \(progress)")
      } catch {
        hasUnsyncedProgress = true  // SIREN: try again with the next update or on leaving
        AppLogger.viewModel.error("Failed to sync ebook progress: \(error)")
      }
    }
  }

  /// Sends the position the throttle held back, or that failed to send.
  func flushUnsyncedProgress() {
    guard hasUnsyncedProgress else { return }
    lastProgressUpdate = nil
    syncProgressToServer(progress)
  }

  var isAtEndOfBook: Bool {
    guard
      let position = navigator?.currentLocation?.locations.position,
      !positions.isEmpty
    else {
      return false
    }

    return position >= positions.count
  }

  func finishBook() async {
    guard let bookID else { return }

    do {
      logFailedSave(to: AppLogger.viewModel) { try MediaProgress.markAsFinished(for: bookID) }  // SIREN
      try await audiobookshelf.progress.markAsFinished(bookID: bookID)
    } catch {
      AppLogger.viewModel.error("Failed to mark ebook as finished: \(error)")
    }
  }
}
