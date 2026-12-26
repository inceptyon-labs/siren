import API
import Foundation
import Logging
import Models

extension BookPlayerModel {
  func updateMediaProgress() {
    Task { @MainActor in
      do {
        if isPlaying, sessionManager.current == nil {
          AppLogger.player.warning("Playback active with no session - recreating session")
          Task {
            do {
              try await setupSession(forceTranscode: false)
              if let player, isPlayerUsingRemoteURL() {
                moveProgress(to: player.time)
                reloadPlayer()
              }
            } catch {
              AppLogger.player.error("Failed to recreate session: \(error)")
            }
          }
          return
        }

        if isPlaying, let lastTime = lastPlaybackAt {
          let timeListened = Date().timeIntervalSince(lastTime)
          sessionManager.current?.pendingListeningTime += timeListened
          lastPlaybackAt = Date()
        }

        mediaProgress.lastPlayedAt = Date()
        mediaProgress.lastUpdate = Date()
        mediaProgress.playbackSpeed = speed.value
        if mediaProgress.duration > 0 {
          mediaProgress.progress = mediaProgress.currentTime / mediaProgress.duration
        }
        updateNarrationProgress()
        try mediaProgress.save()
      } catch {
        AppLogger.player.error("Failed to update playback progress: \(error)")
        Toast(error: "Failed to update playback progress").show()
      }

      syncSessionProgress()  // SIREN: the server still gets it if the save fails

      nowPlaying.update()
    }
  }

  private func updateNarrationProgress() {
    if narrationProgressSync == nil, let localBook = item as? LocalBook {
      narrationProgressSync = NarrationProgressSync(book: localBook, mediaProgress: mediaProgress)
    }
    narrationProgressSync?.update()
  }

  func handlePlaybackStateChange(_ isNowPlaying: Bool) {
    AppLogger.player.debug(
      "🎵 handlePlaybackStateChange: isNowPlaying=\(isNowPlaying), current isPlaying=\(isPlaying)"
    )

    let now = Date()

    if isNowPlaying && !isPlaying {
      AppLogger.player.debug("🎵 State: Starting playback")
      PlaybackHistory.record(itemID: id, action: .play, position: mediaProgress.currentTime)
      lastPlaybackAt = now
      mediaProgress.lastPlayedAt = Date()
      sessionManager.notifyPlaybackStarted()
    } else if !isNowPlaying && isPlaying {
      AppLogger.player.debug("🎵 State: Stopping playback")
      if let player {
        mediaProgress.currentTime = max(player.time, mediaProgress.currentTime)
      }
      PlaybackHistory.record(itemID: id, action: .pause, position: mediaProgress.currentTime)
      if let lastPlaybackAt {
        let timeListened = now.timeIntervalSince(lastPlaybackAt)
        sessionManager.current?.pendingListeningTime += timeListened
        mediaProgress.lastPlayedAt = Date()
        syncSessionProgress()
      }
      lastPlaybackAt = nil

      if mediaProgress.duration > 0 {
        mediaProgress.progress = mediaProgress.currentTime / mediaProgress.duration
      }

      recordBookCompletionIfNeeded(autoPlayNext: false)
      sessionManager.notifyPlaybackStopped()
    } else {
      AppLogger.player.debug(
        "🎵 State: No change (isNowPlaying=\(isNowPlaying), isPlaying=\(isPlaying))"
      )
    }

    logFailedSave(to: AppLogger.player) { try mediaProgress.save() }  // SIREN

    isPlaying = isNowPlaying
  }

  func recordBookCompletionIfNeeded(autoPlayNext: Bool) {
    guard
      !hasRecordedCompletion,
      !mediaProgress.isFinished,
      chapters?.isShuffled != true,
      mediaProgress.duration > 0,
      mediaProgress.remaining <= 60
    else { return }

    if let chapters, chapters.repeatMode != .off {
      if autoPlayNext { repeatItem() }
      return
    }

    hasRecordedCompletion = true
    mediaProgress.currentTime = mediaProgress.duration
    if let session = sessionManager.current {
      session.currentTime = mediaProgress.duration
      session.updatedAt = Date()
      session.pendingListeningTime = max(session.pendingListeningTime, 1)
      logFailedSave(to: AppLogger.player) { try session.save() }  // SIREN
    }

    markItemAsFinished()

    ReviewRequestManager.shared.recordBookCompletion()
    let handOffToNextItem = (timer as? TimerPickerSheetViewModel)?.handOffToNextItem() ?? true
    playerManager.playNext(autoPlay: autoPlayNext && handOffToNextItem)
  }

  private func markItemAsFinished() {
    if let localBook = item as? LocalBook {
      Task {
        do {
          try await localBook.markAsFinished()
        } catch {
          AppLogger.player.error("Failed to mark book as finished: \(error)")
        }
      }
    } else if let episodeID, let podcastID {
      Task {
        do {
          logFailedSave(to: AppLogger.player) { try MediaProgress.markAsFinished(for: episodeID) }  // SIREN
          let episodeProgressID = "\(podcastID)/\(episodeID)"
          try await audiobookshelf.progress.markAsFinished(bookID: episodeProgressID)
        } catch {
          AppLogger.player.error("Failed to mark episode as finished: \(error)")
        }
      }
    }
  }

  private func repeatItem() {
    guard let player else { return }
    AppLogger.player.debug("🔁 Repeat enabled — restarting book from start")
    mediaProgress.currentTime = 0
    mediaProgress.progress = 0
    chapters?.currentIndex = 0
    Task { @MainActor in
      player.seek(to: 0)
      player.resume()
    }
  }
}
