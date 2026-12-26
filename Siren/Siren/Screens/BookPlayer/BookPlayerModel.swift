import API
import AVFoundation
import Combine
import Logging
import MediaPlayer
import Models
import SwiftUI

final class BookPlayerModel: BookPlayer.Model {
  let audiobookshelf = Audiobookshelf.shared
  let playerManager = PlayerManager.shared
  let sessionManager = SessionManager.shared
  let userPreferences = UserPreferences.shared

  let audioSession = AVAudioSession.sharedInstance()
  var player: AudioPlayer?

  var cancellables = Set<AnyCancellable>()
  var item: (any PlayableItem)?
  var itemObservation: Task<Void, Never>?
  var mediaProgress: MediaProgress
  var episodeID: String?
  var lastSyncedTime: Double = 0
  var pendingPlay: Bool = false
  var pendingSeekTime: TimeInterval?

  var lastPlaybackAt: Date?

  let downloadManager = DownloadManager.shared

  var nowPlaying: NowPlayingManager
  var widgetManager: WidgetManager

  var recoveryAttempts = 0
  var maxRecoveryAttempts = 3
  var isRecovering = false
  var recoveredPosition: TimeInterval = 0
  var interruption: (beganAt: Date, wasRouteDisconnect: Bool)?
  private var smartRewind = SmartRewind()
  var positionSyncCheck: Task<Void, Never>?
  var positionSyncShownAt: TimeInterval?
  var volumeObservation: NSKeyValueObservation?
  private var hasPlayedThisSession = false
  var hasRecordedCompletion = false
  var narrationProgressSync: NarrationProgressSync?

  convenience init(_ book: Book) {
    self.init(
      id: book.id,
      item: nil,
      title: book.title,
      author: book.authorName,
      coverURL: book.coverURL(raw: true),
      nowPlayingCoverURL: book.coverURL(raw: true),
      widgetCoverURL: book.coverURL(raw: false),
      duration: book.duration > 0 ? book.duration : (try? LocalBook.fetch(bookID: book.id))?.duration ?? 0
    )
  }

  convenience init(_ item: LocalBook) {
    self.init(
      id: item.bookID,
      item: item,
      title: item.title,
      author: item.authorNames,
      coverURL: item.coverURL(raw: true),
      nowPlayingCoverURL: item.coverURL(raw: true),
      widgetCoverURL: item.coverURL(raw: false),
      duration: item.duration
    )
  }

  convenience init(_ episode: LocalEpisode) {
    self.init(
      id: episode.episodeID,
      podcastID: episode.podcast?.podcastID,
      episodeID: episode.episodeID,
      item: episode,
      title: episode.title,
      author: episode.podcast?.author,
      podcastTitle: episode.podcast?.title,
      coverURL: episode.coverURL,
      nowPlayingCoverURL: episode.coverURL(raw: true),
      widgetCoverURL: episode.coverURL(),
      duration: episode.duration
    )
  }

  convenience init(
    _ episode: PodcastEpisode,
    podcastID: String,
    podcastTitle: String,
    podcastAuthor: String?,
    coverURL: URL?
  ) {
    self.init(
      id: episode.id,
      podcastID: podcastID,
      episodeID: episode.id,
      item: nil,
      title: episode.title,
      author: podcastAuthor,
      podcastTitle: podcastTitle,
      coverURL: coverURL,
      nowPlayingCoverURL: coverURL,
      widgetCoverURL: coverURL,
      duration: episode.duration ?? 0
    )
  }

  private init(
    id: String,
    podcastID: String? = nil,
    episodeID: String? = nil,
    item: (any PlayableItem)?,
    title: String,
    author: String?,
    podcastTitle: String? = nil,
    coverURL: URL?,
    nowPlayingCoverURL: URL?,
    widgetCoverURL: URL?,
    duration: TimeInterval
  ) {
    self.item = item
    self.episodeID = episodeID

    do {
      self.mediaProgress = try MediaProgress.getOrCreate(for: id, duration: duration)
    } catch {
      // A full disk shouldn't crash the player
      AppLogger.player.error("Failed to create MediaProgress for \(id): \(error)")
      self.mediaProgress = MediaProgress(bookID: id, id: nil, duration: duration)
    }

    nowPlaying = NowPlayingManager(
      id: id,
      title: title,
      author: author,
      podcastTitle: podcastTitle,
      coverURL: nowPlayingCoverURL,
      current: mediaProgress.currentTime,
      duration: mediaProgress.duration
    )

    widgetManager = WidgetManager(
      id: id,
      title: title,
      author: author,
      coverURL: widgetCoverURL
    )

    let isBook = episodeID == nil

    super.init(
      id: id,
      podcastID: podcastID,
      title: title,
      author: author,
      coverURL: coverURL,
      speed: FloatPickerSheet.Model(),
      timer: TimerPickerSheet.Model(),
      bookmarks: isBook ? BookmarkViewerSheet.Model() : nil,
      history: PlaybackHistorySheet.Model(),
      playbackProgress: PlaybackProgressViewModel(itemID: id, mediaProgress: mediaProgress, title: title)
    )

    setupDownloadStateBinding()
    if isBook {
      setupPageMatch()
      refreshPositionSyncOffer()
    }
    setupHistory()

    onLoad()
  }

  isolated deinit {
    itemObservation?.cancel()
    positionSyncCheck?.cancel()
  }

  override var secondsFromStartOfBook: TimeInterval {
    player?.time ?? mediaProgress.currentTime
  }

  override func onTogglePlaybackTapped() {
    if isPlaying {
      onPauseTapped()
    } else {
      onPlayTapped()
    }
  }

  override func onPauseTapped() {
    pendingPlay = false
    interruption = nil
    player?.pause()
  }

  override func onPlayTapped() {
    if timer.extendIfNeeded() { return }

    if let player, player.isWaitingForData {
      player.waitForData()
      return
    }

    guard player != nil, !isLoading else {
      pendingPlay = true
      return
    }

    if mediaProgress.remaining <= 1 {
      return
    }

    isLoading = true

    if sessionManager.current == nil {
      AppLogger.player.warning("Session was closed, recreating and reloading player")

      pendingPlay = true
      Task {
        do {
          try await setupSession(forceTranscode: false)
          AppLogger.player.info("Session recreated successfully")

          if isPlayerUsingRemoteURL() {
            AppLogger.player.info("Player using remote URLs, reloading with new session")
            pendingPlay = false
            reloadPlayer()
          }
          isLoading = false
          resumePlayback()
        } catch {
          AppLogger.player.error("Failed to recreate session: \(error)")
          isLoading = false
          pendingPlay = false
          guard playerManager.current === self else { return }
          Toast(error: "Couldn't reconnect. Please try again.").show()
        }
      }
      return
    }

    resumePlayback()
  }

  private func resumePlayback() {
    guard let player else { return }

    if !hasPlayedThisSession, userPreferences.smartRewindOnSessionStart {
      applySmartRewind(reason: .sessionStart)
    } else {
      applySmartRewind(reason: .afterPause)
    }
    hasPlayedThisSession = true

    lastSyncedTime = mediaProgress.currentTime
    player.resume()

    if userPreferences.pauseAtZeroVolume, audioSession.outputVolume == 0 {
      raiseVolumeOrPause()
    }

    if let timerViewModel = timer as? TimerPickerSheetViewModel {
      timerViewModel.activateAutoTimerIfNeeded()
    }

    pendingPlay = false
  }

  private func raiseVolumeOrPause() {
    AppLogger.player.info("Playback started with volume at 0, raising system volume")
    MPVolumeView.setSystemVolume(0.3)

    Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(500))
      guard let self, self.audioSession.outputVolume == 0 else { return }
      AppLogger.player.info("Volume still at 0 after raising, pausing playback")
      self.onPauseTapped()
    }
  }

  override func onSkipForwardTapped(seconds: Double) {
    guard let player else { return }
    let currentTime = player.time
    let newTime = currentTime + seconds
    seekToTime(newTime)
  }

  override func onSkipBackwardTapped(seconds: Double) {
    guard let player else { return }
    let currentTime = player.time
    let newTime = max(0, currentTime - seconds)
    seekToTime(newTime)
  }

  override func onBookmarksTapped() {
    if let player {
      bookmarks?.currentTime = Int(ceil(player.time))
    }
    bookmarks?.isPresented = true
  }

  func getCurrentTime() -> Int? {
    guard let player else { return nil }
    return Int(ceil(player.time))
  }

  override func onPageMatchTapped() {
    guard let localBook = try? LocalBook.fetch(bookID: id) else {
      Toast(error: String(localized: "This audiobook isn't available on this device yet.")).show()
      return
    }

    let model = PageMatchViewModel(context: BookSyncContext(localBook: localBook))
    model.onFinished = { [weak self] in
      self?.pageMatch = nil
    }
    pageMatch = model
  }

  private func setupPageMatch() {
    guard #available(iOS 26.0, *), PageScannerView.isSupported else { return }
    supportsPageMatch = true
  }

  private func setupHistory() {
    history = PlaybackHistorySheetViewModel(
      itemID: id,
      title: title
    ) { [weak self] time in
      self?.seekToTime(time)
    }
  }

  override func onPositionSyncOfferAccepted() {
    onPositionSyncTapped()
  }

  override func onPositionSyncTapped() {
    positionSyncMessage = nil
    positionSyncShownAt = nil

    guard let localBook = try? LocalBook.fetch(bookID: id) else {
      Toast(error: String(localized: "This audiobook isn't available on this device yet.")).show()
      return
    }

    let model = PositionSyncViewModel(context: BookSyncContext(localBook: localBook))
    model.onFinished = { [weak self] in
      self?.positionSync = nil
    }
    positionSync = model
  }

  override func onPositionSyncDismissed(_ scope: PositionSyncOffer.Dismissal) {
    positionSyncMessage = nil
    positionSyncShownAt = nil
    positionSyncCheck?.cancel()

    guard let ebookProgress = mediaProgress.ebookProgress else { return }
    PositionSyncOffer.dismiss(.toAudiobook, bookID: id, at: ebookProgress, scope: scope)
  }

  override func onAppear() {
    refreshPositionSyncOffer()
  }

  override func onHistoryTapped() {
    history?.isPresented = true
  }

  override func onDownloadTapped() {
    if let localBook = item as? LocalBook {
      switch downloadState {
      case .downloading:
        downloadState = .notDownloaded
        downloadManager.cancelDownload(for: id)
      case .downloaded:
        localBook.removeDownload()
      case .notDownloaded:
        downloadState = .downloading(progress: 0)
        try? localBook.download()
      }
    } else if let episode = item as? LocalEpisode, let podcast = episode.podcast {
      switch downloadState {
      case .downloading:
        downloadState = .notDownloaded
        downloadManager.cancelDownload(for: episode.episodeID)
      case .downloaded:
        downloadManager.deleteEpisodeDownload(episodeID: episode.episodeID, podcastID: podcast.podcastID)
      case .notDownloaded:
        downloadState = .downloading(progress: 0)
        downloadManager.startDownload(episode)
      }
    }
  }
}

extension BookPlayerModel {
  func seekToTime(_ time: TimeInterval) {
    guard let player else {
      pendingSeekTime = time
      smartRewind.positionChosen()
      moveProgress(to: time)
      AppLogger.player.debug("Player not ready, storing pending seek to \(time)s")
      return
    }

    smartRewind.positionChosen()
    moveProgress(to: time)

    player.seek(to: time)
    AppLogger.player.debug("Seeked to position: \(time)s")
    if player.isPlaying, let model = self.playbackProgress as? PlaybackProgressViewModel {
      model.updateProgress()
    }
    PlaybackHistory.record(itemID: id, action: .seek, position: time)
  }

  func moveProgress(to time: TimeInterval) {
    mediaProgress.currentTime = time

    guard mediaProgress.duration > 0, mediaProgress.duration.isFinite else { return }
    mediaProgress.progress = time / mediaProgress.duration
  }

  func stopPlayer() {
    hasRecordedCompletion = true
    player?.stop()
    player = nil

    PlaybackHistory.record(itemID: id, action: .pause, position: mediaProgress.currentTime)

    volumeObservation?.invalidate()
    volumeObservation = nil

    itemObservation?.cancel()
    cancellables.removeAll()

    nowPlaying.clear()
    widgetManager.clear()
  }
}

extension BookPlayerModel {
  func applySmartRewind(reason: SmartRewind.Reason) {
    guard let newTime = smartRewind.target(for: reason, mediaProgress: mediaProgress, chapters: chapters) else {
      return
    }
    let currentTime = mediaProgress.currentTime

    moveProgress(to: newTime)
    mediaProgress.lastPlayedAt = Date()

    player?.seek(to: newTime)

    AppLogger.player.info(
      "Smart rewind applied (\(String(describing: reason))): rewound \(String(format: "%.1f", currentTime - newTime))s"
    )
  }
}
