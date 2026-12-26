import AVFoundation
import Combine
import Foundation
import MediaPlayer

extension PlayerManager {
  func setupRemoteCommandCenter() {
    let audioSession = AVAudioSession.sharedInstance()
    let mix = AudioSession.configure()
    if !mix, audioSession.isCarPlayConnected || !audioSession.secondaryAudioShouldBeSilencedHint {
      Task { await AudioSession.activate() }
    }

    let commandCenter = MPRemoteCommandCenter.shared()

    addPlaybackCommands(to: commandCenter)
    addSkipCommands(to: commandCenter)
    addTrackCommands(to: commandCenter)
    addPositionCommand(to: commandCenter)
    addRateCommand(to: commandCenter)
    addSeekCommands(to: commandCenter)

    observeSkipIntervalChanges()
  }

  private func addPlaybackCommands(to commandCenter: MPRemoteCommandCenter) {
    commandCenter.playCommand.isEnabled = true
    commandCenter.playCommand.addTarget { [weak self] _ in
      guard let self, let current else { return .commandFailed }

      current.onPlayTapped()

      return .success
    }

    commandCenter.pauseCommand.isEnabled = true
    commandCenter.pauseCommand.addTarget { [weak self] _ in
      guard let self, let current else { return .commandFailed }

      if current.timer.extendIfNeeded() { return .success }

      current.onPauseTapped()

      return .success
    }

    commandCenter.togglePlayPauseCommand.isEnabled = true
    commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
      guard let self, let current else { return .commandFailed }

      if current.timer.extendIfNeeded() { return .success }

      current.onTogglePlaybackTapped()

      return .success
    }

    commandCenter.stopCommand.isEnabled = true
    commandCenter.stopCommand.addTarget { [weak self] _ in
      guard let self, let current else { return .commandFailed }

      current.onPauseTapped()

      return .success
    }
  }

  private func addSkipCommands(to commandCenter: MPRemoteCommandCenter) {
    commandCenter.skipForwardCommand.isEnabled = !userPreferences.lockScreenNextPreviousUsesChapters
    commandCenter.skipForwardCommand.preferredIntervals = [
      NSNumber(value: userPreferences.skipForwardInterval)
    ]
    commandCenter.skipForwardCommand.addTarget { [weak self] event in
      guard let self, let current else { return .commandFailed }

      let interval: Double
      if let skipEvent = event as? MPSkipIntervalCommandEvent, skipEvent.interval > 0 {
        interval = skipEvent.interval
      } else {
        interval = userPreferences.skipForwardInterval
      }

      current.onSkipForwardTapped(seconds: interval)

      return .success
    }

    commandCenter.skipBackwardCommand.isEnabled = !userPreferences.lockScreenNextPreviousUsesChapters
    commandCenter.skipBackwardCommand.preferredIntervals = [
      NSNumber(value: userPreferences.skipBackwardInterval)
    ]
    commandCenter.skipBackwardCommand.addTarget { [weak self] event in
      guard let self, let current else { return .commandFailed }

      let interval: Double
      if let skipEvent = event as? MPSkipIntervalCommandEvent, skipEvent.interval > 0 {
        interval = skipEvent.interval
      } else {
        interval = userPreferences.skipBackwardInterval
      }

      current.onSkipBackwardTapped(seconds: interval)

      return .success
    }
  }

  private func addTrackCommands(to commandCenter: MPRemoteCommandCenter) {
    commandCenter.nextTrackCommand.isEnabled = true
    commandCenter.nextTrackCommand.addTarget { [weak self] _ in
      guard let self, let current else { return .commandFailed }

      if userPreferences.lockScreenNextPreviousUsesChapters, let chapters = current.chapters, !chapters.chapters.isEmpty
      {
        chapters.onNextChapterTapped()
      } else {
        current.onSkipForwardTapped(seconds: userPreferences.skipForwardInterval)
      }
      return .success
    }

    commandCenter.previousTrackCommand.isEnabled = true
    commandCenter.previousTrackCommand.addTarget { [weak self] _ in
      guard let self, let current else { return .commandFailed }

      if userPreferences.lockScreenNextPreviousUsesChapters, let chapters = current.chapters, !chapters.chapters.isEmpty
      {
        chapters.onPreviousChapterTapped()
      } else {
        current.onSkipBackwardTapped(seconds: userPreferences.skipBackwardInterval)
      }

      return .success
    }
  }

  private func addPositionCommand(to commandCenter: MPRemoteCommandCenter) {
    commandCenter.changePlaybackPositionCommand.isEnabled =
      userPreferences.lockScreenAllowPlaybackPositionChange
    commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let self, let current = current as? BookPlayerModel else { return .commandFailed }

      guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
        return .commandFailed
      }

      if userPreferences.showFullBookDuration {
        current.seekToTime(positionEvent.positionTime)
      } else {
        let offset = current.chapters?.current?.start ?? 0
        current.seekToTime(offset + positionEvent.positionTime)
      }

      return .success
    }
  }

  private func addRateCommand(to commandCenter: MPRemoteCommandCenter) {
    commandCenter.changePlaybackRateCommand.isEnabled = true
    commandCenter.changePlaybackRateCommand.supportedPlaybackRates = [0.7, 1.0, 1.2, 1.5, 1.7, 2.0].map {
      NSNumber(value: $0)
    }
    commandCenter.changePlaybackRateCommand.addTarget { [weak self] event in
      guard let self, let current else { return .commandFailed }

      guard let rateEvent = event as? MPChangePlaybackRateCommandEvent else {
        return .commandFailed
      }

      current.speed.onValueChanged(Double(rateEvent.playbackRate))

      return .success
    }
  }

  private func addSeekCommands(to commandCenter: MPRemoteCommandCenter) {
    commandCenter.seekForwardCommand.isEnabled = true
    commandCenter.seekForwardCommand.addTarget { [weak self] _ in
      guard let self, let current else { return .commandFailed }

      current.onSkipForwardTapped(seconds: self.userPreferences.skipForwardInterval)

      return .success
    }

    commandCenter.seekBackwardCommand.isEnabled = true
    commandCenter.seekBackwardCommand.addTarget { [weak self] _ in
      guard let self, let current else { return .commandFailed }

      current.onSkipBackwardTapped(seconds: userPreferences.skipBackwardInterval)

      return .success
    }
  }

  private func observeSkipIntervalChanges() {
    userPreferences.objectWillChange
      .debounce(for: .milliseconds(100), scheduler: RunLoop.main)
      .sink { [weak self] _ in
        self?.updateRemoteCommand()
      }
      .store(in: &cancellables)
  }

  private func updateRemoteCommand() {
    let commandCenter = MPRemoteCommandCenter.shared()

    commandCenter.skipForwardCommand.isEnabled = !userPreferences.lockScreenNextPreviousUsesChapters
    commandCenter.skipForwardCommand.preferredIntervals = [
      NSNumber(value: userPreferences.skipForwardInterval)
    ]

    commandCenter.skipBackwardCommand.isEnabled = !userPreferences.lockScreenNextPreviousUsesChapters
    commandCenter.skipBackwardCommand.preferredIntervals = [
      NSNumber(value: userPreferences.skipBackwardInterval)
    ]

    commandCenter.changePlaybackPositionCommand.isEnabled =
      userPreferences.lockScreenAllowPlaybackPositionChange
  }
}
