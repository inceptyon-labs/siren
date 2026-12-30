import AVFoundation
import Combine

/// Trim silence: shortens the long pauses in downloaded books by jumping through them, using the
/// pauses `SirenAudioScan` finds ahead of where you're listening. A jump restarts the sound after
/// about 0.16 s (0.9 s while the equalizer or voice boost is on, which run on an audio tap). That
/// wait is silent and counts toward the silence kept at the start of the pause, so the jump comes
/// sooner. Only pauses long enough to come out ahead are trimmed. Normal leaves a pause about 0.5 s
/// long and Strong about 0.3 s, with less room before the next word; with the equalizer or voice
/// boost on, about 1.2 s and 1.1 s. Streamed books play as they are: the player
/// can't see far enough ahead in them to cut a pause without clipping the next word.
@MainActor
final class SirenTrimSilence {
  static var isOn: Bool { UserDefaults.standard.bool(forKey: SirenSettings.trimSilence) }

  /// The setting now, then each change, on the main queue.
  static var changes: AnyPublisher<Bool, Never> {
    NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
      .map { _ in isOn }
      .prepend(isOn)
      .removeDuplicates()
      .receive(on: DispatchQueue.main)
      .eraseToAnyPublisher()
  }

  /// Listening time trim silence has saved, in seconds, across every book.
  static var saved: Double { UserDefaults.standard.double(forKey: SirenSettings.trimSilenceSaved) }

  static var isStrong: Bool { UserDefaults.standard.bool(forKey: SirenSettings.trimSilenceStrong) }

  /// Silence kept at the start of a pause and before the next word (in the book's time), and the
  /// least a jump must save (in real time, at 1× or slower).
  private struct Level {
    var keepStart: Double
    var keepEnd: Double
    var leastSaving: Double
  }
  private static let normal = Level(keepStart: 0.3, keepEnd: 0.25, leastSaving: 0.3)
  private static let strong = Level(keepStart: 0.15, keepEnd: 0.15, leastSaving: 0.15)
  /// How long the sound takes to restart after a jump, without and with an audio tap.
  private static let restart = 0.16
  private static let restartWithTap = 0.9
  /// Silence always kept at the start of a pause, so the last word isn't cut short.
  private static let leastKeepStart = 0.05
  /// How often to look for a pause coming up, in real seconds.
  private static let interval = 0.05

  private weak var player: AVQueuePlayer?
  private var timer: Timer?
  /// Goes off when the next jump is due, if that's before the next look.
  private var jumpTimer: Timer?
  private var isJumping = false
  private var heldUntil = Date.distantPast
  private var unsaved = 0.0

  init(player: AVQueuePlayer) {
    self.player = player
  }

  func setEnabled(_ on: Bool) {
    timer?.invalidate()
    timer = nil
    jumpTimer?.invalidate()
    guard on else { return save() }
    let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] timer in
      MainActor.assumeIsolated {
        guard let self else { return timer.invalidate() }
        self.step()
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  /// A seek of your own: no jump for a moment, so it isn't canceled by one.
  func hold() {
    heldUntil = Date(timeIntervalSinceNow: 1)
  }

  private func step() {
    jumpTimer?.invalidate()
    guard let player, player.timeControlStatus == .playing else { return save() }
    guard !isJumping, Date() >= heldUntil, let item = player.currentItem,
      let file = (item.asset as? AVURLAsset)?.url, file.isFileURL
    else { return }
    let time = item.currentTime().seconds
    guard time.isFinite else { return }
    SirenAudioScan.shared.scan(file, from: time)
    let level = Self.isStrong ? Self.strong : Self.normal
    let restart = item.audioMix == nil ? Self.restart : Self.restartWithTap
    // The jump is in the book's seconds; the restart is real time.
    let rate = Double(max(player.defaultRate, 0.1))
    let keepStart = max(level.keepStart - restart * rate, Self.leastKeepStart)
    guard let pause = SirenAudioScan.shared.pause(in: file, endingAfter: time) else { return }
    let wait = (pause.lowerBound + keepStart - time) / rate
    guard wait <= 0 else {
      if wait < Self.interval { step(after: wait) }
      return
    }
    let target = pause.upperBound - level.keepEnd
    let jump = target - time
    let saving = jump / rate - restart
    // A pause goes by sooner at a faster speed, so a jump may save less there. Not with an audio tap:
    // its restart is too long for a small saving.
    let leastSaving = item.audioMix == nil ? level.leastSaving / max(rate, 1) : level.leastSaving
    guard saving >= leastSaving else { return }

    isJumping = true
    item.seek(to: CMTime(seconds: target, preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) {
      finished in
      Task { @MainActor [weak self] in
        guard let self else { return }
        isJumping = false
        guard finished else { return }
        unsaved += saving
        if unsaved >= 5 { save() }
      }
    }
  }

  /// Steps again when a jump is due. Everything is checked again then, in case you paused or moved.
  private func step(after wait: Double) {
    let timer = Timer(timeInterval: max(wait, 0.002), repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.step() }
    }
    RunLoop.main.add(timer, forMode: .common)
    jumpTimer = timer
  }

  private func save() {
    guard unsaved > 0 else { return }
    UserDefaults.standard.set(Self.saved + unsaved, forKey: SirenSettings.trimSilenceSaved)
    unsaved = 0
  }
}
