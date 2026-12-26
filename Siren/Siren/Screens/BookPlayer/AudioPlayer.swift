import API
import AVFoundation
import AudioToolbox
import Combine
import CoreAudio
import Logging
import MediaToolbox
import Models
import UIKit

final class AudioPlayer {
  enum PlaybackState {
    case playing
    case paused
    case stopped
    case buffering
    case ready
    case error
  }

  enum Event {
    case timeUpdate(TimeInterval)
    case stateChanged(PlaybackState)
    case seek(TimeInterval)
    case rateChanged(Float)
    case finished
    case stalled
    case gaveUpWaiting
    case error(Error?)
  }

  private let player = AVQueuePlayer()
  private let eqContext = EQContext()
  private var eqEnabled = false
  // Voice boost runs on the equalizer's tap, with or without the equalizer
  private var voiceBoost = false
  private var needsTap: Bool { eqEnabled || voiceBoost }
  private lazy var trimmer = SirenTrimSilence(player: player)
  private let mediaProgress: MediaProgress
  private var session: PlaybackSession
  private var tracks: [Track] = []
  private(set) var currentTrackIndex: Int = 0
  private var lastQueuedIndex: Int = -1
  private var timeObserver: Any?
  private var cancellables = Set<AnyCancellable>()
  private var itemObservers = Set<AnyCancellable>()
  /// Whether playback was asked for. A failed stream leaves it as it was; `pause()` clears it.
  private(set) var wantsPlayback = false
  private var decodeRetryCount = 0
  private var decodeRetryTime: TimeInterval?
  private var pendingSeekTarget: TimeInterval?
  private var resumeTask: Task<Void, Never>?
  private var stallCheck: Task<Void, Never>?
  private var dataWait: Task<Void, Never>?
  private var backgroundTask = UIBackgroundTaskIdentifier.invalid
  private var lastHeard = Date.distantPast

  let events = PassthroughSubject<Event, Never>()

  var time: TimeInterval {
    let seconds = player.currentSeconds
    guard player.currentItem != nil, seconds >= 0 else { return mediaProgress.currentTime }
    guard !tracks.isEmpty else { return seconds }
    let track = tracks[currentTrackIndex]
    return track.startOffset + min(seconds, track.duration)
  }

  var isPlaying: Bool {
    player.timeControlStatus == .playing
  }

  var isPlaybackActive: Bool {
    player.timeControlStatus != .paused
  }

  /// Whether playback goes on by itself once the stream has more audio.
  var isWaitingForData: Bool {
    dataWait != nil
  }

  /// Whether the book was sounding a moment ago, as opposed to a stream that never started.
  var wasJustHeard: Bool {
    Date().timeIntervalSince(lastHeard) < 10
  }

  func isPositioned(at target: TimeInterval) -> Bool {
    if let pendingSeekTarget {
      return abs(pendingSeekTarget - target) <= 1
    }
    guard player.currentItem?.status == .readyToPlay else { return false }
    return abs(time - target) <= 1
  }

  var isUsingRemoteURLs: Bool {
    tracks.contains { url(for: $0)?.isFileURL == false }
  }

  var volume: Float {
    get { player.volume }
    set { player.volume = newValue }
  }

  var rate: Float {
    get { player.defaultRate }
    set {
      player.defaultRate = newValue
      if player.timeControlStatus == .playing {
        player.rate = newValue
      }
      events.send(.rateChanged(newValue))
    }
  }

  init(mediaProgress: MediaProgress, session: PlaybackSession) {
    self.mediaProgress = mediaProgress
    self.session = session
    player.allowsExternalPlayback = false
    player.automaticallyWaitsToMinimizeStalling = false
    setupObservers()
    // Voice boost follows its setting
    SirenVoiceBoost.changes.sink { [weak self] in self?.setVoiceBoost($0) }.store(in: &cancellables)
    // Trim silence follows its setting
    SirenTrimSilence.changes.sink { [weak self] in self?.trimmer.setEnabled($0) }.store(in: &cancellables)
  }

  deinit {
    removeTimeObserver()
  }

  func setQueue(for session: PlaybackSession) {
    let wasPlaying = isPlaying || isWaitingForData
    wantsPlayback = wasPlaying
    pendingSeekTarget = nil
    resetDecodeRetry()
    self.session = session
    self.tracks = session.tracks.filter { url(for: $0) != nil }

    guard !self.tracks.isEmpty else {
      player.removeAllItems()
      return
    }

    AppLogger.player.info("Playing from \(self.isUsingRemoteURLs ? "remote" : "local") files")

    addTimeObserver()

    let (trackIndex, offset) = trackAndOffset(for: mediaProgress.currentTime)
    currentTrackIndex = trackIndex
    loadQueue(from: trackIndex, seekTo: offset, autoPlay: wasPlaying)
  }

  func pause() {
    wantsPlayback = false
    hold()
  }

  /// Stops the sound without taking it as a pause, as while the stream reconnects.
  func hold() {
    resumeTask?.cancel()
    player.pause()
    if isWaitingForData {
      // The connection may be dead; playing again opens a new one
      player.removeAllItems()
      itemObservers.removeAll()
      endDataWait()
      events.send(.stateChanged(.paused))
    }
  }

  func resume() {
    guard !tracks.isEmpty else {
      events.send(.error(nil))
      return
    }

    wantsPlayback = true

    AudioSession.configure()

    resumeTask?.cancel()
    resumeTask = Task {
      let activated = await AudioSession.activate()

      guard !Task.isCancelled, wantsPlayback else {
        events.send(.stateChanged(isPlaying ? .playing : .paused))
        return
      }

      if isPlaying {
        events.send(.stateChanged(.playing))
      } else if player.currentItem == nil || player.currentItem?.status == .failed {
        let (trackIndex, offset) = trackAndOffset(for: mediaProgress.currentTime)
        currentTrackIndex = trackIndex
        loadQueue(from: trackIndex, seekTo: offset, autoPlay: true)
      } else {
        if pendingSeekTarget != mediaProgress.currentTime {
          seek(to: mediaProgress.currentTime)
        }
        player.play()

        if !activated {
          events.send(.stateChanged(isPlaying ? .playing : .paused))
        }
      }
    }
  }

  func stop() {
    wantsPlayback = false
    resumeTask?.cancel()
    pendingSeekTarget = nil
    removeTimeObserver()
    player.pause()
    player.removeAllItems()
    endDataWait()
    AudioSession.deactivate()
    events.send(.stateChanged(.stopped))
  }

  func seek(to time: TimeInterval) {
    // Trim silence doesn't jump over your seek
    trimmer.hold()
    mediaProgress.currentTime = time
    pendingSeekTarget = time

    guard !tracks.isEmpty else {
      player.seek(
        to: CMTime(seconds: time, preferredTimescale: 1000),
        toleranceBefore: .zero,
        toleranceAfter: .zero
      ) { [weak self] _ in
        if self?.pendingSeekTarget == time {
          self?.pendingSeekTarget = nil
        }
        self?.events.send(.seek(time))
      }
      return
    }

    let (targetIndex, offset) = trackAndOffset(for: time)

    if targetIndex == currentTrackIndex {
      player.seek(
        to: CMTime(seconds: offset, preferredTimescale: 1000),
        toleranceBefore: .zero,
        toleranceAfter: .zero
      ) { [weak self] _ in
        if self?.pendingSeekTarget == time {
          self?.pendingSeekTarget = nil
        }
        self?.events.send(.seek(time))
      }
      return
    }

    guard tracks.indices.contains(targetIndex) else {
      pendingSeekTarget = nil
      return
    }

    loadQueue(from: targetIndex, seekTo: offset, autoPlay: isPlaying)
    pendingSeekTarget = nil
    events.send(.seek(time))
  }

}

private extension AudioPlayer {
  static let maxQueuedItems = 3

  func loadQueue(from index: Int, seekTo offset: TimeInterval, autoPlay: Bool) {
    guard tracks.indices.contains(index) else { return }

    player.removeAllItems()
    currentTrackIndex = index
    lastQueuedIndex = index - 1
    topUpQueue()

    if offset > 0, let firstItem = player.items().first {
      firstItem.seek(
        to: CMTime(seconds: offset, preferredTimescale: 1000),
        toleranceBefore: .zero,
        toleranceAfter: .zero,
        completionHandler: nil
      )
    }

    if autoPlay {
      player.play()
      player.rate = player.defaultRate
    }
  }

  func topUpQueue() {
    while player.items().count < Self.maxQueuedItems {
      let nextIndex = lastQueuedIndex + 1
      guard tracks.indices.contains(nextIndex) else { break }
      lastQueuedIndex = nextIndex
      guard let item = makeItem(at: nextIndex) else { continue }
      player.insert(item, after: nil)
    }
    applyEQToUpcoming()
  }

  func makeItem(at index: Int) -> AVPlayerItem? {
    guard index < tracks.count, let url = url(for: tracks[index]) else { return nil }
    return AVPlayerItem(
      url: url,
      headers: Audiobookshelf.shared.authentication.server?.customHeaders,
      preciseTiming: tracks[index].codec?.lowercased() == "opus"
    )
  }

  func url(for track: Track) -> URL? {
    session.url(for: track)
  }

  func trackIndex(for item: AVPlayerItem) -> Int? {
    guard let url = (item.asset as? AVURLAsset)?.url else { return nil }
    return tracks.firstIndex { self.url(for: $0) == url }
  }

  func applyEQToUpcoming() {
    // Voice boost needs the tap too
    guard needsTap else { return }
    Task { [weak self] in await self?.attachEQ() }
  }

  private func attachEQ() async {
    for item in player.items().prefix(2) where item.audioMix == nil {
      await applyEQ(to: item)
    }
  }

  func trackAndOffset(for time: TimeInterval) -> (Int, TimeInterval) {
    guard !tracks.isEmpty else { return (0, time) }

    let totalDuration = tracks.reduce(0) { $0 + $1.duration }
    let clampedTime = max(0, min(time, totalDuration))

    for (i, track) in tracks.enumerated() {
      let trackEnd = track.startOffset + track.duration
      if clampedTime < trackEnd || i == tracks.count - 1 {
        return (i, clampedTime - track.startOffset)
      }
    }

    return (0, 0)
  }
}

extension AudioPlayer {
  private static let dataWaitLimit: TimeInterval = 120
  /// Audio to have before playing on, so a slow stream doesn't stop again at once.
  private static let bufferBeforeResuming: TimeInterval = 10
  private static let failedRetryInterval: TimeInterval = 5
  /// A connection that brings nothing for this long is replaced; it may be one from before the dropout.
  private static let deadConnectionLimit: TimeInterval = 15
  /// A long book's file can take a while to open, before it has any audio.
  private static let openingLimit: TimeInterval = 30

  /// Plays on once the stream has enough audio, and gives up after two minutes without it.
  /// Called again, it starts the two minutes over.
  func waitForData() {
    AppLogger.player.info("Waiting for the stream to have more audio")
    dataWait?.cancel()
    dataWait = Task { [weak self] in await self?.playWhenBuffered() }
    // Without sound, iOS soon suspends an app in the background
    endBackgroundTask()
    backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Waiting for audio") { [weak self] in
      self?.endBackgroundTask()
    }
    // AVPlayer's own waiting starts again on a moment of audio, and stutters
    player.pause()
    events.send(.stateChanged(.buffering))
  }

  private func playWhenBuffered() async {
    let deadline = Date(timeIntervalSinceNow: Self.dataWaitLimit)
    var loadedEnd = player.currentItem?.loadedEnd
    var lastData = Date()

    while true {
      let limit: TimeInterval
      switch player.currentItem?.status {
      case .readyToPlay: limit = Self.deadConnectionLimit
      case .unknown: limit = Self.openingLimit
      default: limit = Self.failedRetryInterval
      }
      if let item = player.currentItem, item.loadedEnd != loadedEnd {
        loadedEnd = item.loadedEnd
        lastData = Date()
      } else if Date().timeIntervalSince(lastData) >= limit {
        AppLogger.player.info("No data, opening a new connection")
        let (trackIndex, offset) = trackAndOffset(for: mediaProgress.currentTime)
        loadQueue(from: trackIndex, seekTo: offset, autoPlay: false)
        loadedEnd = nil
        lastData = Date()
      }

      try? await Task.sleep(for: .seconds(1))
      guard !Task.isCancelled else { return }

      // Checked first: iOS can suspend the app meanwhile, and sound that late would be a surprise
      guard Date() < deadline else { break }
      if player.currentItem?.hasBuffered(Self.bufferBeforeResuming) == true {
        endDataWait()
        player.play()
        return
      }
    }

    AppLogger.player.warning("No more audio within \(Self.dataWaitLimit)s, pausing")
    pause()
    events.send(.gaveUpWaiting)
  }

  private func endDataWait() {
    dataWait?.cancel()
    dataWait = nil
    endBackgroundTask()
  }

  private func endBackgroundTask() {
    guard backgroundTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(backgroundTask)
    backgroundTask = .invalid
  }

  /// AVPlayer reports a stall only in the middle of a file, and says it's playing one that hasn't
  /// opened yet. A file that doesn't start, such as the book's next one, counts as a stall after a
  /// few seconds.
  private func checkForStall() {
    guard isUsingRemoteURLs else { return }
    stallCheck = Task { [weak self] in
      try? await Task.sleep(for: .seconds(3))
      guard !Task.isCancelled, let self, self.wantsPlayback, !self.isSounding else { return }
      self.events.send(.stalled)
    }
  }

  private var isSounding: Bool {
    isPlaying && player.currentItem?.status == .readyToPlay
  }
}

private extension AVPlayerItem {
  var loadedEnd: TimeInterval? {
    loadedTimeRanges.map { $0.timeRangeValue.end.seconds }.max()
  }

  /// Whether that much is loaded from the current place on, or all there is to the end.
  func hasBuffered(_ seconds: TimeInterval) -> Bool {
    guard status == .readyToPlay,
      let range = loadedTimeRanges.map(\.timeRangeValue).first(where: { $0.containsTime(currentTime()) })
    else { return false }
    return (range.end - currentTime()).seconds >= seconds || range.end.seconds >= duration.seconds - 0.5
  }
}

private extension AudioPlayer {
  static let maxDecodeRetries = 10
  static let decodeRetryRewind: TimeInterval = 1
  static let decodeRetryStableDuration: TimeInterval = 3

  /// Works around Apple's xHE-AAC (USAC) decoder bug FB22340742, where AVPlayer reports
  /// "Cannot Decode" at certain positions and stays broken until the queue is rebuilt.
  /// Rebuilding the queue a second earlier usually gets past the bad spot.
  /// Returns true when the failure was taken over and playback was restarted.
  func recoverFromDecodeFailure(_ error: Error?) -> Bool {
    guard let error = error as? NSError,
      error.domain == AVFoundationErrorDomain,
      error.code == AVError.Code.decodeFailed.rawValue,
      !tracks.isEmpty
    else { return false }

    guard decodeRetryCount < Self.maxDecodeRetries else {
      AppLogger.player.error("Decode failure persists after \(Self.maxDecodeRetries) retries, giving up")
      resetDecodeRetry()
      return false
    }

    let position = player.currentSeconds > 0 ? time : mediaProgress.currentTime
    let retryTime = max(0, position - Self.decodeRetryRewind)

    decodeRetryCount += 1
    decodeRetryTime = retryTime

    AppLogger.player.warning(
      "Decode failure at \(position), retry \(decodeRetryCount)/\(Self.maxDecodeRetries) from \(retryTime)"
    )

    let (trackIndex, offset) = trackAndOffset(for: retryTime)
    loadQueue(from: trackIndex, seekTo: offset, autoPlay: wantsPlayback)
    mediaProgress.currentTime = retryTime

    return true
  }

  func resetDecodeRetryIfStable() {
    guard let decodeRetryTime, time > decodeRetryTime + Self.decodeRetryStableDuration else { return }
    resetDecodeRetry()
  }

  func resetDecodeRetry() {
    decodeRetryCount = 0
    decodeRetryTime = nil
  }
}

private extension AudioPlayer {
  func setupObservers() {
    player.publisher(for: \.timeControlStatus)
      .removeDuplicates()
      .sink { [weak self] status in
        guard let self else { return }
        self.stallCheck?.cancel()
        switch status {
        case .paused:
          self.events.send(.stateChanged(.paused))
        case .playing:
          self.endDataWait()
          self.events.send(.stateChanged(.playing))
          if !self.isSounding {
            self.checkForStall()
          }
        case .waitingToPlayAtSpecifiedRate:
          self.events.send(.stateChanged(.buffering))
          self.checkForStall()
        default:
          break
        }
      }
      .store(in: &cancellables)

    player.publisher(for: \.currentItem)
      .sink { [weak self] item in
        self?.handleCurrentItemChange(item)
      }
      .store(in: &cancellables)
  }

  func handleCurrentItemChange(_ item: AVPlayerItem?) {
    guard let item else { return }
    if let index = trackIndex(for: item) {
      currentTrackIndex = index
    }
    AppLogger.player.debug("Now playing track \(self.currentTrackIndex)/\(self.tracks.count)")
    observeItem(item)
    topUpQueue()
  }

  func observeItem(_ item: AVPlayerItem) {
    itemObservers.removeAll()

    item.publisher(for: \.status)
      .removeDuplicates()
      .sink { [weak self] status in
        guard let self else { return }
        switch status {
        case .readyToPlay:
          self.events.send(.stateChanged(.ready))
        case .failed:
          AppLogger.player.error("Player item failed: \(item.error?.localizedDescription ?? "Unknown")")
          guard !self.recoverFromDecodeFailure(item.error) else { return }
          self.player.pause()
          self.player.removeAllItems()
          self.events.send(.error(item.error))
        default:
          break
        }
      }
      .store(in: &itemObservers)

    NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
      .sink { [weak self] _ in
        guard let self else { return }
        let remainingItems = self.player.items()
        if remainingItems.isEmpty || remainingItems == [item] {
          self.events.send(.finished)
        }
      }
      .store(in: &itemObservers)

    NotificationCenter.default.publisher(for: AVPlayerItem.playbackStalledNotification, object: item)
      .sink { [weak self] _ in
        AppLogger.player.warning("Playback stalled")
        self?.events.send(.stalled)
      }
      .store(in: &itemObservers)

    NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
      .sink { [weak self] notification in
        guard let self else { return }
        let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
        AppLogger.player.error("Failed to play to end: \(error?.localizedDescription ?? "Unknown")")
        guard !self.recoverFromDecodeFailure(error) else { return }
        if self.isUsingRemoteURLs {
          // This item can't go on; playing again makes a new one
          self.player.removeAllItems()
        }
        self.events.send(.stalled)
      }
      .store(in: &itemObservers)

    NotificationCenter.default.publisher(for: AVPlayerItem.newErrorLogEntryNotification, object: item)
      .sink { _ in
        guard let entry = item.errorLog()?.events.last else { return }
        AppLogger.player.error("Player error log: \(entry.errorStatusCode) - \(entry.errorComment ?? "")")
      }
      .store(in: &itemObservers)
  }

  func addTimeObserver() {
    removeTimeObserver()
    let interval = CMTime(seconds: 0.5, preferredTimescale: 1000)
    timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
      guard let self, self.player.currentSeconds > 0 else { return }
      self.resetDecodeRetryIfStable()
      if self.isPlaying, self.time > self.mediaProgress.currentTime {
        self.lastHeard = Date()
      }
      self.events.send(.timeUpdate(self.time))
    }
  }

  func removeTimeObserver() {
    if let observer = timeObserver {
      player.removeTimeObserver(observer)
      timeObserver = nil
    }
  }
}

private extension AVPlayer {
  var currentSeconds: TimeInterval {
    currentTime().seconds.isNaN ? 0 : currentTime().seconds
  }
}

extension AudioPlayer {
  func setEQPreamp(_ value: Float) {
    eqContext.setPreamp(value)
  }

  func setEQBand(_ index: Int, gain: Float) {
    eqContext.setBandGain(index, gain: gain)
  }

  func setLevelingStrength(_ strength: LevelingStrength) {
    eqContext.setLevelingStrength(strength)
  }

  func setEQEnabled(_ enabled: Bool) {
    guard eqEnabled != enabled else { return }
    // The tap stays on while voice boost needs it
    let hadTap = needsTap
    eqEnabled = enabled
    eqContext.setEQEnabled(enabled)
    updateTap(hadTap: hadTap)
  }

  func setVoiceBoost(_ on: Bool) {
    guard voiceBoost != on else { return }
    let hadTap = needsTap
    voiceBoost = on
    eqContext.setVoiceBoost(on)
    updateTap(hadTap: hadTap)
  }

  // Attaches or removes the tap when whether it's needed changes
  private func updateTap(hadTap: Bool) {
    let enabled = needsTap
    guard enabled != hadTap, player.currentItem != nil else { return }

    let time = mediaProgress.currentTime
    Task { [weak self] in
      guard let self else { return }
      if enabled {
        await attachEQ()
      } else {
        for item in player.items() {
          item.audioMix = nil
        }
      }
      seek(to: time)
    }
  }

  final class EQContext {
    static let bandFrequencies: [Float] = [60, 150, 400, 1000, 2400, 6000, 15000]

    private(set) var engine: AVAudioEngine?
    private(set) var eq: AVAudioUnitEQ?
    private(set) var compressor: AVAudioUnitEffect?
    private var sourceNode: AVAudioSourceNode?
    private var outputBuffer: AVAudioPCMBuffer?
    private var inputBufferList: UnsafeMutablePointer<AudioBufferList>?
    var levelingStrength: LevelingStrength = .off {
      didSet { compressor?.bypass = effectiveLeveling == .off }
    }
    var preamp: Float = 0
    var bandGains: [Float]
    // Voice boost adds its own bands and leveling; the equalizer's apply only while it's on
    private var eqEnabled = false
    private(set) var voiceBoost = false

    var eqHasEffect: Bool { eqEnabled && (preamp != 0 || bandGains.contains { $0 != 0 }) }

    init() {
      bandGains = [Float](repeating: 0, count: Self.bandFrequencies.count)
    }

    func prepare(format: AVAudioFormat, maxFrames: AVAudioFrameCount) {
      unprepare()

      let newEngine = AVAudioEngine()
      // Plus voice boost's bands
      let newEQ = AVAudioUnitEQ(numberOfBands: Self.bandFrequencies.count + SirenVoiceBoost.bandCount)

      for (i, freq) in Self.bandFrequencies.enumerated() {
        let band = newEQ.bands[i]
        band.filterType = .parametric
        band.frequency = freq
        band.bandwidth = 1.0
        band.bypass = false
      }
      // Voice boost's bands
      SirenVoiceBoost.configure(Array(newEQ.bands[Self.bandFrequencies.count...]))

      let newCompressor = AVAudioUnitEffect(
        audioComponentDescription: AudioComponentDescription(
          componentType: kAudioUnitType_Effect,
          componentSubType: kAudioUnitSubType_DynamicsProcessor,
          componentManufacturer: kAudioUnitManufacturer_Apple,
          componentFlags: 0,
          componentFlagsMask: 0
        )
      )
      newCompressor.bypass = effectiveLeveling == .off

      let srcNode = AVAudioSourceNode(format: format) { [weak self] _, _, _, audioBufferList in
        guard let self, let input = self.inputBufferList else { return noErr }
        let dst = UnsafeMutableAudioBufferListPointer(audioBufferList)
        let src = UnsafeMutableAudioBufferListPointer(input)
        for i in 0..<min(dst.count, src.count) {
          if let dstData = dst[i].mData, let srcData = src[i].mData {
            memcpy(dstData, srcData, Int(min(dst[i].mDataByteSize, src[i].mDataByteSize)))
          }
        }
        return noErr
      }

      newEngine.attach(srcNode)
      newEngine.attach(newEQ)
      newEngine.attach(newCompressor)
      newEngine.connect(srcNode, to: newEQ, format: format)
      newEngine.connect(newEQ, to: newCompressor, format: format)
      newEngine.connect(newCompressor, to: newEngine.mainMixerNode, format: format)

      do {
        try newEngine.enableManualRenderingMode(.realtime, format: format, maximumFrameCount: maxFrames)
        try newEngine.start()
        outputBuffer = AVAudioPCMBuffer(pcmFormat: newEngine.manualRenderingFormat, frameCapacity: maxFrames)
        self.engine = newEngine
        self.eq = newEQ
        self.compressor = newCompressor
        self.sourceNode = srcNode
        // Gains and bypass from the current settings
        applyBands()
        applyLevelingParameters()
      } catch {
        AppLogger.player.error("EQ engine setup failed: \(error)")
      }
    }

    func process(numberFrames: CMItemCount, bufferListInOut: UnsafeMutablePointer<AudioBufferList>) {
      guard let outputBuffer else { return }

      inputBufferList = bufferListInOut

      let frameCount = AVAudioFrameCount(numberFrames)
      outputBuffer.frameLength = frameCount

      var err: OSStatus = noErr
      let status = engine?.manualRenderingBlock(frameCount, outputBuffer.mutableAudioBufferList, &err)

      guard status == .success else { return }

      let src = UnsafeMutableAudioBufferListPointer(outputBuffer.mutableAudioBufferList)
      let dst = UnsafeMutableAudioBufferListPointer(bufferListInOut)
      for i in 0..<min(dst.count, src.count) {
        if let dstData = dst[i].mData, let srcData = src[i].mData {
          memcpy(dstData, srcData, Int(src[i].mDataByteSize))
        }
      }
    }

    func unprepare() {
      engine?.stop()
      engine = nil
      eq = nil
      compressor = nil
      sourceNode = nil
      outputBuffer = nil
      inputBufferList = nil
    }

    func setPreamp(_ value: Float) {
      preamp = value
      // Gains apply through applyBands
      applyBands()
    }

    func setBandGain(_ index: Int, gain: Float) {
      guard index < bandGains.count else { return }
      bandGains[index] = gain
      // Gains apply through applyBands
      applyBands()
    }

    func setEQEnabled(_ enabled: Bool) {
      eqEnabled = enabled
      applyBands()
      applyLevelingParameters()
    }

    func setVoiceBoost(_ on: Bool) {
      voiceBoost = on
      applyBands()
      applyLevelingParameters()
    }

    // The equalizer's gains while it's on (flat otherwise), and voice boost's bands while
    // that's on
    private func applyBands() {
      guard let eq else { return }
      eq.globalGain = eqEnabled ? preamp : 0
      for (i, gain) in bandGains.enumerated() {
        eq.bands[i].gain = eqEnabled ? gain : 0
      }
      for band in eq.bands[bandGains.count...] {
        band.bypass = !voiceBoost
      }
      eq.bypass = !eqHasEffect && !voiceBoost
    }

    // The equalizer's leveling while it's on, at least medium with voice boost
    private var effectiveLeveling: LevelingStrength {
      let chosen = eqEnabled ? levelingStrength : .off
      guard voiceBoost, chosen.rawValue < SirenVoiceBoost.leveling.rawValue else { return chosen }
      return SirenVoiceBoost.leveling
    }

    func setLevelingStrength(_ strength: LevelingStrength) {
      levelingStrength = strength
      applyLevelingParameters()
    }

    private func applyLevelingParameters() {
      // Effective leveling (voice boost)
      compressor?.bypass = effectiveLeveling == .off
      guard let unit = compressor?.audioUnit, let params = effectiveLeveling.parameters else { return }
      AudioUnitSetParameter(unit, kDynamicsProcessorParam_Threshold, kAudioUnitScope_Global, 0, params.threshold, 0)
      AudioUnitSetParameter(unit, kDynamicsProcessorParam_HeadRoom, kAudioUnitScope_Global, 0, params.headroom, 0)
      AudioUnitSetParameter(unit, kDynamicsProcessorParam_AttackTime, kAudioUnitScope_Global, 0, params.attack, 0)
      AudioUnitSetParameter(unit, kDynamicsProcessorParam_ReleaseTime, kAudioUnitScope_Global, 0, params.release, 0)
      AudioUnitSetParameter(unit, kDynamicsProcessorParam_OverallGain, kAudioUnitScope_Global, 0, params.makeupGain, 0)
    }
  }

  func applyEQ(to item: AVPlayerItem) async {
    guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }

    let context = eqContext
    let clientInfo = Unmanaged.passRetained(context).toOpaque()

    var callbacks = MTAudioProcessingTapCallbacks(
      version: kMTAudioProcessingTapCallbacksVersion_0,
      clientInfo: UnsafeMutableRawPointer(clientInfo)
    ) { _, clientInfo, tapStorageOut in
      tapStorageOut.pointee = clientInfo
    } finalize: { tap in
      let storage = MTAudioProcessingTapGetStorage(tap)
      Unmanaged<AudioPlayer.EQContext>.fromOpaque(storage).release()
    } prepare: { tap, maxFrames, processingFormat in
      let storage = MTAudioProcessingTapGetStorage(tap)
      let ctx = Unmanaged<AudioPlayer.EQContext>.fromOpaque(storage).takeUnretainedValue()
      guard let format = AVAudioFormat(streamDescription: processingFormat) else { return }
      ctx.prepare(format: format, maxFrames: AVAudioFrameCount(maxFrames))
    } unprepare: { tap in
      let storage = MTAudioProcessingTapGetStorage(tap)
      let ctx = Unmanaged<AudioPlayer.EQContext>.fromOpaque(storage).takeUnretainedValue()
      ctx.unprepare()
    } process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
      guard
        MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut, flagsOut, nil, numberFramesOut)
          == noErr
      else {
        return
      }
      let storage = MTAudioProcessingTapGetStorage(tap)
      let ctx = Unmanaged<AudioPlayer.EQContext>.fromOpaque(storage).takeUnretainedValue()
      ctx.process(numberFrames: numberFrames, bufferListInOut: bufferListInOut)
    }

    var tap: MTAudioProcessingTap?
    guard
      MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &tap)
        == noErr
    else {
      return
    }

    let params = AVMutableAudioMixInputParameters(track: track)
    params.audioTapProcessor = tap

    let audioMix = AVMutableAudioMix()
    audioMix.inputParameters = [params]
    item.audioMix = audioMix
  }
}

extension LevelingStrength {
  var parameters: (threshold: Float, headroom: Float, attack: Float, release: Float, makeupGain: Float)? {
    switch self {
    case .off: nil
    case .low: (-18, 8, 0.001, 0.2, 4)
    case .medium: (-24, 6, 0.001, 0.2, 7)
    case .high: (-30, 5, 0.001, 0.2, 10)
    }
  }
}

extension AVPlayerItem {
  convenience init(url: URL, headers: [String: String]?, preciseTiming: Bool) {
    var options: [String: Any] = [AVURLAssetPreferPreciseDurationAndTimingKey: preciseTiming]
    if !url.isFileURL, let headers, !headers.isEmpty {
      options["AVURLAssetHTTPHeaderFieldsKey"] = headers
    }
    self.init(asset: AVURLAsset(url: url, options: options))
  }
}
