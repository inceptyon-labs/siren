import API
import Foundation
import Logging
import Models

extension DownloadManager {
  private func removeDownloadedFiles(id: String, directories: [URL]) {
    cancelDownload(for: id)
    DownloadRecords.deleteRequest(for: id)

    for directory in directories {
      try? FileManager.default.removeItem(at: directory)
    }

    downloadStates[id] = .notDownloaded
  }

  func deleteDownload(for bookID: String) {
    guard let serverID = Audiobookshelf.shared.authentication.server?.id else {
      AppLogger.download.error("No active server for deletion")
      Toast(error: "No active server").show()
      return
    }

    removeDownloadedFiles(
      id: bookID,
      directories: [
        DownloadStorage.audiobookDirectory(serverID: serverID, bookID: bookID),
        DownloadStorage.ebookDirectory(serverID: serverID, bookID: bookID),
        DownloadStorage.narrationDirectory(serverID: serverID, bookID: bookID),
      ]
    )

    DownloadCovers.removeCover(itemID: bookID)

    if let book = try? LocalBook.fetch(bookID: bookID) {
      if PlayerManager.shared.current?.id == bookID {
        clearDownloadedPaths(of: book)
      } else {
        NarrationImporter.shared.removeNarration(from: book)
        logFailedSave(to: AppLogger.download) { try book.delete() }  // SIREN
      }
    }

    AppLogger.download.info("Deleted download for book: \(bookID)")
  }

  func deleteEbookDownload(for bookID: String) {
    guard let serverID = Audiobookshelf.shared.authentication.server?.id else {
      AppLogger.download.error("No active server for deletion")
      Toast(error: "No active server").show()
      return
    }

    cancelDownload(for: bookID)
    DownloadRecords.deleteRequest(for: bookID)
    try? FileManager.default.removeItem(at: DownloadStorage.ebookDirectory(serverID: serverID, bookID: bookID))

    let audiobookDirectory = DownloadStorage.audiobookDirectory(serverID: serverID, bookID: bookID)
    if !FileManager.default.fileExists(atPath: audiobookDirectory.path) {
      DownloadCovers.removeCover(itemID: bookID)
    }

    if let book = try? LocalBook.fetch(bookID: bookID) {
      NarrationImporter.shared.removeNarration(from: book)
      book.ebookFile = nil
      if book.localCoverURL == nil {
        book.coverFile = nil
      }
      logFailedSave(to: AppLogger.download) { try book.save() }  // SIREN
    }

    AppLogger.download.info("Deleted ebook download for book: \(bookID)")
  }

  func deleteEpisodeDownload(episodeID: String, podcastID: String) {
    guard let serverID = Audiobookshelf.shared.authentication.server?.id else {
      AppLogger.download.error("No active server for deletion")
      Toast(error: "No active server").show()
      return
    }

    removeDownloadedFiles(
      id: episodeID,
      directories: [DownloadStorage.episodeDirectory(serverID: serverID, podcastID: podcastID, episodeID: episodeID)]
    )

    DownloadCovers.removeCover(itemID: episodeID)

    if let episode = try? LocalEpisode.fetch(episodeID: episodeID) {
      if PlayerManager.shared.current?.id == episodeID {
        episode.track?.relativePath = nil
        episode.coverFile = nil
        logFailedSave(to: AppLogger.download) { try episode.save() }  // SIREN
      } else {
        logFailedSave(to: AppLogger.download) { try episode.delete() }  // SIREN
      }
    }

    AppLogger.download.info("Deleted download for episode: \(episodeID)")
  }

  private func clearDownloadedPaths(of book: LocalBook) {
    NarrationImporter.shared.removeNarration(from: book)
    for track in book.tracks {
      track.relativePath = nil
    }
    book.ebookFile = nil
    book.coverFile = nil
    logFailedSave(to: AppLogger.download) { try book.save() }  // SIREN
  }

  func removeCompleted() {
    guard UserPreferences.shared.removeDownloadOnCompletion else { return }

    let currentPlayingID = PlayerManager.shared.current?.id

    for (id, state) in downloadStates {
      guard state == .downloaded, id != currentPlayingID else { continue }
      guard let progress = try? MediaProgress.fetch(bookID: id), progress.isFinished else { continue }

      if let episode = try? LocalEpisode.fetch(episodeID: id), let podcastID = episode.podcast?.podcastID {
        deleteEpisodeDownload(episodeID: id, podcastID: podcastID)
      } else {
        deleteDownload(for: id)
      }
    }
  }

  func deleteAllServerData() async {
    if let active, active.isForActiveProfile {
      cancelDownload(for: active.itemID)
    } else {
      stopActiveDownload()
    }

    for task in await session.allTasks {
      task.cancel()
    }

    for request in (try? DownloadRequest.fetchAll()) ?? [] {
      logFailedSave(to: AppLogger.download) { try request.delete() }  // SIREN
    }

    do {
      let directories = try FileManager.default.contentsOfDirectory(
        at: DownloadStorage.appGroupContainer,
        includingPropertiesForKeys: [.isDirectoryKey]
      )

      for directory in directories {
        for name in ["audiobooks", "ebooks", "narration", "episodes", "covers"] {
          try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
      }

      for book in (try? LocalBook.fetchAll()) ?? [] {
        clearDownloadedPaths(of: book)
      }
      for episode in (try? LocalEpisode.fetchAll()) ?? [] {
        episode.track?.relativePath = nil
        logFailedSave(to: AppLogger.download) { try episode.save() }  // SIREN
      }

      downloadStates = downloadStates.mapValues { _ in .notDownloaded }

      AppLogger.download.info("Deleted all server data")
    } catch {
      AppLogger.download.error(
        "Failed to delete all server data: \(error.localizedDescription)"
      )
    }
  }

  func cleanupPartialDownload(
    itemID: String,
    kind: DownloadRequest.Kind,
    podcastID: String?
  ) {
    guard let serverID = Audiobookshelf.shared.authentication.server?.id else { return }

    switch kind {
    case .book, .ebook:
      cleanupPartialBook(itemID: itemID, kind: kind, serverID: serverID)
    case .episode:
      guard let podcastID else { return }
      cleanupPartialEpisode(itemID: itemID, podcastID: podcastID, serverID: serverID)
    }
  }

  private func cleanupPartialBook(itemID: String, kind: DownloadRequest.Kind, serverID: String) {
    guard let book = try? LocalBook.fetch(bookID: itemID) else { return }

    let audioComplete = !book.tracks.isEmpty && book.tracks.allSatisfy { $0.relativePath != nil }

    if kind == .book, !audioComplete {
      try? FileManager.default.removeItem(
        at: DownloadStorage.audiobookDirectory(serverID: serverID, bookID: itemID)
      )
      for track in book.tracks {
        track.relativePath = nil
      }
    }

    if book.ebookFile == nil {
      try? FileManager.default.removeItem(
        at: DownloadStorage.ebookDirectory(serverID: serverID, bookID: itemID)
      )
    }

    if book.ebookFile == nil,
      book.tracks.allSatisfy({ $0.relativePath == nil }),
      PlayerManager.shared.current?.id != itemID
    {
      logFailedSave(to: AppLogger.download) { try book.delete() }  // SIREN
    } else {
      logFailedSave(to: AppLogger.download) { try book.save() }  // SIREN
    }
  }

  private func cleanupPartialEpisode(itemID: String, podcastID: String, serverID: String) {
    guard let episode = try? LocalEpisode.fetch(episodeID: itemID) else { return }
    guard episode.track?.relativePath == nil else { return }

    try? FileManager.default.removeItem(
      at: DownloadStorage.episodeDirectory(serverID: serverID, podcastID: podcastID, episodeID: itemID)
    )

    if PlayerManager.shared.current?.id != itemID {
      logFailedSave(to: AppLogger.download) { try episode.delete() }  // SIREN
    }
  }
}
