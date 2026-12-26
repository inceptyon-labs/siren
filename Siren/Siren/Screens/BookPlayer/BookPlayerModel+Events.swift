import Combine
import Foundation
import Logging
import Models

extension BookPlayerModel {
  func setupPlayerCallbacks() {
    guard let player else { return }

    player.events
      .sink { [weak self] event in
        guard let self else { return }
        switch event {
        case .timeUpdate(let globalTime):
          self.onTimeChanged(globalTime)

        case .stateChanged(let newState):
          self.onStateChanged(newState)

        case .stalled:
          self.handleStall()

        case .gaveUpWaiting:
          Toast(error: "The connection didn't come back. Tap Play to try again.").show()

        case .error(let error):
          AppLogger.player.error("Player error: \(error?.localizedDescription ?? "Unknown")")
          self.isLoading = player.isWaitingForData
          self.handleStreamFailure(error: error)

        case .finished:
          self.isLoading = false
          if self.mediaProgress.duration > 0 {
            self.mediaProgress.currentTime = self.mediaProgress.duration
          }
          self.recordBookCompletionIfNeeded(autoPlayNext: true)
          player.pause()

        case .seek, .rateChanged:
          break
        }
      }
      .store(in: &cancellables)

    setupInterruptionObservers()
  }

  private func onStateChanged(_ newState: AudioPlayer.PlaybackState) {
    isWaitingForData = player?.isWaitingForData == true

    switch newState {
    case .playing:
      self.handlePlaybackStateChange(true)
      self.isLoading = false
      (self.timer as? TimerPickerSheetViewModel)?.resumeLiveActivityIfNeeded()
    case .paused, .stopped:
      self.handlePlaybackStateChange(false)
      self.isLoading = false
      (self.timer as? TimerPickerSheetViewModel)?.pauseLiveActivityIfNeeded()
    case .buffering:
      self.isLoading = true
    case .ready:
      self.isLoading = false
      if self.pendingPlay {
        self.onPlayTapped()
      }
    case .error:
      self.isLoading = false
    }
    if isWaitingForData {
      isLoading = true
    }
    self.nowPlaying.update()
    self.widgetManager.update()
  }

  private func onTimeChanged(_ globalTime: TimeInterval) {
    resetRecoveryAttemptsIfStable(at: globalTime)

    if globalTime > 0 || self.mediaProgress.currentTime == 0 {
      if abs(self.mediaProgress.currentTime - globalTime) > 5 {
        AppLogger.player.debug(
          "onTimeChanged overwrite: mediaProgress.currentTime=\(self.mediaProgress.currentTime) -> globalTime=\(globalTime) isPlaying=\(self.isPlaying)"
        )
      }
      self.mediaProgress.currentTime = globalTime
    }

    if abs(globalTime - lastSyncedTime) >= 10 {
      lastSyncedTime = globalTime
      self.updateMediaProgress()
      AutoDownload.startAfterListening(item, id: id)
      self.dismissPositionSyncIfListeningOn(at: globalTime)

      if UserPreferences.shared.lockScreenShowRemainingInTitle {
        self.nowPlaying.update()
      }
    }
  }
}

extension BookPlayerModel {
  func observeSpeedChanged() {
    withObservationTracking {
      _ = speed.value
    } onChange: { [weak self] in
      guard let self else { return }

      RunLoop.main.perform {
        (self.playbackProgress as? PlaybackProgressViewModel)?.updateProgress()
        self.observeSpeedChanged()
      }
    }
  }

  func observeMediaProgress() {
    withObservationTracking {
      _ = mediaProgress.currentTime
    } onChange: { [weak self] in
      guard let self else { return }

      RunLoop.main.perform {
        if !self.isPlaying, let player = self.player, !player.isPositioned(at: self.mediaProgress.currentTime) {
          player.seek(to: self.mediaProgress.currentTime)
        }
        self.observeMediaProgress()
      }
    }
  }
}
