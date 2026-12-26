import API
import AVFoundation
import Combine
import Logging
import Models
import Nuke
import SwiftUI

extension BookPlayerModel {
  func onLoad() {
    isLoading = true
    loadBackgroundColor()

    Task {
      observeMediaProgress()

      await loadLocalBookIfAvailable()
      await loadLocalEpisodeIfAvailable()

      do {
        try await setupSession(forceTranscode: false)

        AutoDownload.startIfNeeded(item)
      } catch {
        AppLogger.player.error("Background session fetch failed: \(error)")
      }

      guard playerManager.current === self else {
        isLoading = false
        return
      }

      await resolveMissingDuration()

      if player == nil {
        do {
          try setupAudioPlayer()
        } catch {
          AppLogger.player.error("Failed to setup player: \(error)")
          Toast(error: "Failed to setup audio player").show()
          playerManager.clearCurrent()
        }
      }

      isLoading = false
    }
  }

  private func loadBackgroundColor() {
    guard let coverURL else { return }
    Task {
      let request = ImageRequest(url: coverURL)
      guard let image = try? await ImagePipeline.shared.image(for: request),
        let palette = image.coverPalette
      else { return }
      withAnimation(.easeIn(duration: 0.5)) {
        self.backgroundColor = Color(palette.background)
        self.secondaryBackgroundColor = Color(palette.secondary)
        self.progressTint = palette.accent.map(Color.init)
      }
    }
  }

  func setupAudioPlayer() throws {
    guard let session = sessionManager.current else {
      throw Audiobookshelf.AudiobookshelfError.networkError("No active session")
    }

    guard !session.tracks.isEmpty else {
      throw Audiobookshelf.AudiobookshelfError.networkError("No playable audio files available")
    }

    let player = AudioPlayer(mediaProgress: mediaProgress, session: session)
    self.player = player

    lastSyncedTime = mediaProgress.currentTime

    player.setQueue(for: session)
    player.volume = Float(userPreferences.volumeLevel)

    configurePlayerComponents(player: player)

    isLoading = false
    if pendingPlay {
      onPlayTapped()
    }
  }

  private func configurePlayerComponents(player: AudioPlayer) {
    setupPlayerCallbacks()

    speed = SpeedPickerSheetViewModel(player: player, mediaProgress: mediaProgress)
    volume = VolumeLevelSheetViewModel(player: player)
    equalizer = EqualizerSheetViewModel(player: player)

    if let localBook = item as? LocalBook {
      bookmarks = BookmarkViewerSheetViewModel(item: .local(localBook), initialTime: 0)
    }

    let sessionChapters = item?.orderedChapters ?? []
    let resolvedChapters: [Models.Chapter]
    if sessionChapters.isEmpty {
      resolvedChapters = [
        Models.Chapter(
          id: 0,
          start: 0,
          end: mediaProgress.duration,
          title: item?.title ?? ""
        )
      ]
      AppLogger.player.debug("No chapters in session info — using synthetic full-book chapter")
    } else {
      resolvedChapters = sessionChapters
      AppLogger.player.debug(
        "Loaded \(sessionChapters.count) chapters from play session info"
      )
    }

    chapters = ChapterPickerSheetViewModel(
      itemID: id,
      podcastID: podcastID,
      chapters: resolvedChapters,
      mediaProgress: mediaProgress,
      player: player
    )

    timer = TimerPickerSheetViewModel(itemID: id, player: player, chapters: chapters, speed: speed)

    if let playbackProgress = playbackProgress as? PlaybackProgressViewModel {
      playbackProgress.configure(
        player: player,
        chapters: chapters,
        speed: speed
      )
    }

    nowPlaying.configure(
      player: player,
      chapters: chapters,
      mediaProgress: mediaProgress
    )

    widgetManager.configure(
      player: player,
      chapters: chapters,
      mediaProgress: mediaProgress,
      playbackProgress: playbackProgress
    )

    observeSpeedChanged()
  }

  private func loadLocalBookIfAvailable() async {
    guard episodeID == nil else { return }

    do {
      if let existingItem = try LocalBook.fetch(bookID: id) {
        if existingItem.isDownloaded, existingItem.tracks.contains(where: { $0.localPath == nil }) {
          AppLogger.player.warning("Downloaded files are missing, removing download")
          downloadManager.deleteDownload(for: id)
        }
        self.item = existingItem
        AppLogger.player.debug(
          "Found existing progress: \(self.mediaProgress.currentTime)s"
        )
      }
    } catch {
      AppLogger.player.error("Failed to load local book item: \(error)")
    }
  }

  private func loadLocalEpisodeIfAvailable() async {
    guard let episodeID else { return }

    do {
      if let existingEpisode = try LocalEpisode.fetch(episodeID: episodeID) {
        self.item = existingEpisode
      }
    } catch {
      AppLogger.player.error("Failed to load local episode: \(error)")
    }
  }

  private func resolveMissingDuration() async {
    guard let session = sessionManager.current,
      session.tracks.count == 1,
      let track = session.tracks.first,
      track.duration <= 0,
      let url = session.url(for: track),
      url.isFileURL,
      let duration = try? await AVURLAsset(url: url).load(.duration).seconds,
      duration.isFinite,
      duration > 0
    else { return }

    AppLogger.player.info("Resolved missing duration from local file: \(duration)s")
    track.duration = duration

    if let localEpisode = item as? LocalEpisode, localEpisode.duration <= 0 {
      localEpisode.duration = duration
    }

    if mediaProgress.duration <= 0 {
      mediaProgress.duration = duration
    }
  }

  func isPlayerUsingRemoteURL() -> Bool {
    player?.isUsingRemoteURLs == true
  }

  func reloadPlayer() {
    guard let player, let session = sessionManager.current else {
      AppLogger.player.warning("Cannot reload player - missing player or session")
      return
    }

    let currentTimeSeconds = max(player.time, mediaProgress.currentTime)
    AppLogger.player.info("Reloading player at position: \(currentTimeSeconds)s")

    player.setQueue(for: session)
    player.volume = Float(userPreferences.volumeLevel)

    if pendingPlay {
      player.resume()
      pendingPlay = false
    }

    AppLogger.player.info("Restored playback position and state after reload")
  }
}

extension BookPlayerModel {
  func setupDownloadStateBinding() {
    let id = id
    let isEpisode = episodeID != nil

    downloadManager.$downloadStates
      .receive(on: DispatchQueue.main)
      .map { states in
        states[id] ?? .notDownloaded
      }
      .sink { [weak self] downloadState in
        self?.downloadState = downloadState
      }
      .store(in: &cancellables)

    itemObservation = Task { [weak self] in
      if isEpisode {
        for await episode in LocalEpisode.observe(episodeID: id) {  // SIREN
          await self?.onItemUpdated(episode)
        }
      } else {
        for await book in LocalBook.observe(bookID: id) {  // SIREN
          await self?.onItemUpdated(book)
        }
      }
    }
  }

  private func onItemUpdated(_ updatedItem: (any PlayableItem)?) async {
    guard !Task.isCancelled, let updatedItem else { return }

    item = updatedItem

    if updatedItem.isDownloaded, isPlayerUsingRemoteURL() {
      AppLogger.player.info("Download completed, refreshing player to use local files")
      try? await setupSession(forceTranscode: false)
      reloadPlayer()
    }
  }
}
