import Foundation
import Logging
import Models

/// Works out how far back playback starts when it resumes.
struct SmartRewind {
  enum Reason {
    case afterPause
    case onInterruption
    case sessionStart
  }

  private static let ceiling: TimeInterval = 3600
  private static let deliberateSeekGrace: TimeInterval = 5
  private static let sessionStartMinimumPause: TimeInterval = 60

  private let userPreferences = UserPreferences.shared
  private var positionedAt: Date?

  mutating func positionChosen() {
    positionedAt = Date()
  }

  mutating func target(
    for reason: Reason,
    mediaProgress: MediaProgress,
    chapters: ChapterPickerSheet.Model?
  ) -> TimeInterval? {
    if let positionedAt, Date().timeIntervalSince(positionedAt) < Self.deliberateSeekGrace {
      self.positionedAt = nil
      AppLogger.player.debug("Smart rewind not applied - the position was chosen deliberately")
      return nil
    }

    guard !mediaProgress.isFinished else {
      AppLogger.player.debug("Smart rewind not applied - book is completed")
      return nil
    }

    let interval = interval(for: reason, lastPlayedAt: mediaProgress.lastPlayedAt)

    guard interval > 0 else {
      AppLogger.player.debug("Smart rewind not applied - interval is 0")
      return nil
    }

    let currentTime = mediaProgress.currentTime
    var rewindTarget = currentTime - interval

    if userPreferences.smartRewindChapterBarrier,
      let chapters = chapters?.chapters, !chapters.isEmpty
    {
      let index = chapters.index(for: currentTime)
      let chapter = chapters[index]
      rewindTarget = max(chapter.start, rewindTarget)
      AppLogger.player.debug(
        "Smart rewind bounded by chapter '\(chapter.title)' starting at \(chapter.start)s"
      )
    }

    let newTime = max(0, rewindTarget)

    guard newTime < currentTime else {
      AppLogger.player.debug("Smart rewind not applied - playhead would not move")
      return nil
    }

    return newTime
  }

  private func interval(for reason: Reason, lastPlayedAt: Date) -> TimeInterval {
    switch reason {
    case .afterPause:
      let pause = Date().timeIntervalSince(lastPlayedAt)
      let threshold = userPreferences.smartRewindAfterPauseThreshold
      guard pause >= threshold else { return 0 }
      let min = userPreferences.smartRewindInterval
      let max = userPreferences.smartRewindMaxInterval
      guard max > 0 else { return min }
      let span = Swift.max(Self.ceiling - threshold, 1)
      let progress = Swift.min(Swift.max((pause - threshold) / span, 0), 1)
      return min + progress * (max - min)
    case .onInterruption:
      return userPreferences.smartRewindOnInterruptionInterval
    case .sessionStart:
      let pause = Date().timeIntervalSince(lastPlayedAt)
      guard pause >= Swift.min(userPreferences.smartRewindAfterPauseThreshold, Self.sessionStartMinimumPause) else {
        return 0
      }
      return userPreferences.smartRewindMaxInterval
    }
  }
}
