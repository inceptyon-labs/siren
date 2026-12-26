import AVFoundation
import Combine
import Logging
import UIKit

extension BookPlayerModel {
  func setupInterruptionObservers() {
    guard volumeObservation == nil else { return }

    NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] notification in
        self?.handleAudioInterruption(notification)
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
      .debounce(for: .milliseconds(500), scheduler: DispatchQueue.main)
      .sink { [weak self] _ in
        self?.handleMediaServicesReset()
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] notification in
        self?.handleRouteChange(notification)
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
      .sink { [weak self] _ in
        self?.positionSyncCheck?.cancel()
      }
      .store(in: &cancellables)

    volumeObservation = audioSession.observe(\.outputVolume, options: [.old, .new]) { [weak self] _, change in
      guard let self, let old = change.oldValue, let new = change.newValue else { return }
      self.handleVolumeChange(from: old, to: new)
    }
  }

  private func handleAudioInterruption(_ notification: Notification) {
    guard let userInfo = notification.userInfo,
      let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
      let type = AVAudioSession.InterruptionType(rawValue: typeValue)
    else {
      return
    }

    switch type {
    case .began:
      AppLogger.player.info("Audio interruption began")
      let reasonValue = userInfo[AVAudioSessionInterruptionReasonKey] as? UInt
      let reason = reasonValue.flatMap(AVAudioSession.InterruptionReason.init(rawValue:))
      interruption = isPlaying || isWaitingForData ? (Date(), reason == .routeDisconnected) : nil
      if isWaitingForData {
        player?.hold()
      }

    case .ended:
      guard sessionManager.current != nil else {
        AppLogger.player.info("Audio interruption ended - not resuming (no active session)")
        interruption = nil
        return
      }

      let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
      let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsValue).contains(.shouldResume)

      if let interruption, !interruption.wasRouteDisconnect,
        shouldResume
          || (Date().timeIntervalSince(interruption.beganAt) < 60 * 5
            && !audioSession.secondaryAudioShouldBeSilencedHint)
      {
        AppLogger.player.info("Audio interruption ended - resuming playback")
        self.interruption = nil
        applySmartRewind(reason: .onInterruption)
        player?.resume()
      } else {
        AppLogger.player.info("Audio interruption ended - not resuming")
        interruption = nil
      }

    @unknown default:
      break
    }
  }

  private func handleRouteChange(_ notification: Notification) {
    guard let userInfo = notification.userInfo,
      let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
      let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue)
    else {
      return
    }

    switch reason {
    case .oldDeviceUnavailable:
      AppLogger.player.info("Audio route changed (old device unavailable) - pausing")
      onPauseTapped()

    case .newDeviceAvailable, .override:
      guard isPlaying, interruption == nil, sessionManager.current != nil else { return }
      AppLogger.player.info("Audio route changed (\(reason.rawValue)) - re-activating session")
      player?.resume()

    default:
      break
    }
  }

  private func handleMediaServicesReset() {
    AppLogger.player.warning(
      "Media services were reset - recreating player and audio session"
    )

    let wasPlaying = isPlaying || isWaitingForData
    player?.stop()
    player = nil

    do {
      try setupAudioPlayer()
      if wasPlaying {
        onPlayTapped()
      }
    } catch {
      AppLogger.player.error("Failed to recreate player after media services reset: \(error)")
      Toast(error: "Playback failed, please try again").show()
    }
  }

  private func handleVolumeChange(from old: Float, to new: Float) {
    guard userPreferences.pauseAtZeroVolume, new == 0, old > 0 else { return }
    AppLogger.player.info("Volume dropped to 0 - pausing playback")
    onPauseTapped()
  }
}
