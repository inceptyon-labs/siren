import Foundation
import Logging
import Models

extension BookPlayerModel {
  /// The stream ran out of audio. Playback goes on by itself if there's more within two minutes.
  func handleStall() {
    guard let player, player.wantsPlayback, player.isUsingRemoteURLs, interruption == nil else {
      AppLogger.player.warning("Playback stalled, pausing")
      isLoading = false
      player?.pause()
      return
    }
    if !player.isWaitingForData {
      if isPlaying {
        handlePlaybackStateChange(false)
      }
      player.waitForData()
    }
  }

  func handleStreamFailure(error: Error?) {
    if isConnectivityError(error) {
      if let player, player.isWaitingForData || player.wasJustHeard {
        return handleStall()
      }
      AppLogger.player.warning("Connectivity error, pausing playback")
      player?.pause()
      Toast(error: "No connection. Try again when you're back online.").show()
      return
    }

    guard !isRecovering else {
      AppLogger.player.debug("Already recovering, skipping duplicate recovery attempt")
      return
    }

    guard recoveryAttempts < maxRecoveryAttempts else {
      AppLogger.player.warning("Max recovery attempts reached, giving up")
      let errorMessage = error?.localizedDescription ?? "Stream unavailable"
      Toast(error: "Playback failed: \(errorMessage)").show()
      playerManager.clearCurrent()
      return
    }

    guard item?.isDownloaded != true else {
      AppLogger.player.debug("Book is downloaded, cannot recover from stream failure")
      return
    }

    isRecovering = true

    AppLogger.player.warning(
      "Stream failure detected (attempt \(self.recoveryAttempts)/\(self.maxRecoveryAttempts))"
    )

    Task {
      await recoverSession()
    }
  }

  private func isConnectivityError(_ error: Error?) -> Bool {
    guard let urlError = error as? URLError else {
      guard let nsError = error as NSError? else { return false }
      return nsError.domain == NSURLErrorDomain
        && [
          NSURLErrorNotConnectedToInternet,
          NSURLErrorNetworkConnectionLost,
          NSURLErrorTimedOut,
          NSURLErrorCannotFindHost,
          NSURLErrorCannotConnectToHost,
          NSURLErrorDNSLookupFailed,
        ].contains(nsError.code)
    }
    return [
      .notConnectedToInternet,
      .networkConnectionLost,
      .timedOut,
      .cannotFindHost,
      .cannotConnectToHost,
      .dnsLookupFailed,
    ].contains(urlError.code)
  }

  private func recoverSession() async {
    guard player != nil else {
      isRecovering = false
      return
    }

    recoveryAttempts += 1

    let isDownloaded = item?.isDownloaded ?? false

    player?.hold()
    isLoading = true

    if !isDownloaded {
      Toast(message: "Reconnecting...").show()
    }

    let delay = min(pow(2.0, Double(recoveryAttempts - 1)), 8.0)
    if delay > 0 && isRecovering {
      try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
    }

    guard playerManager.current === self else {
      isLoading = false
      isRecovering = false
      return
    }

    do {
      if !isDownloaded, recoveryAttempts > 1 {
        sessionManager.clearSession()
      }
      try await setupSession(forceTranscode: recoveryAttempts > 2)

      if !isDownloaded {
        // Still wanted unless you, the sleep timer or an alarm paused it meanwhile. After a call,
        // the end of the interruption resumes it.
        if player?.wantsPlayback == true, interruption == nil {
          pendingPlay = true
        }
        reloadPlayer()
        Toast(message: "Reconnected").show()
      } else {
        AppLogger.player.debug("Session recreated for downloaded book (for progress sync)")
      }

      recoveredPosition = mediaProgress.currentTime
      isLoading = false
      isRecovering = false
    } catch {
      AppLogger.player.error("Failed to recover session: \(error)")

      isLoading = false
      isRecovering = false

      guard playerManager.current === self else { return }

      if recoveryAttempts < maxRecoveryAttempts && !isDownloaded {
        handleStreamFailure(error: error)
      } else {
        Toast(error: "Unable to reconnect. Please try again later.").show()
        playerManager.clearCurrent()
      }
    }
  }

  func resetRecoveryAttemptsIfStable(at globalTime: TimeInterval) {
    if recoveryAttempts > 0, !isRecovering, globalTime - recoveredPosition > 60 {
      recoveryAttempts = 0
    }
  }
}
