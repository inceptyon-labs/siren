import API
import Foundation
import Logging
import Models
import Nuke

/// Keeps the covers of downloaded items on disk.
enum DownloadCovers {
  static func storeCover(itemID: String, fallbackURL: URL?) {
    let remoteURL =
      (try? LocalBook.fetch(bookID: itemID))?.coverURL(raw: true)
      ?? (try? LocalEpisode.fetch(episodeID: itemID))?.coverURL(raw: true)
      ?? fallbackURL

    guard let remoteURL, !remoteURL.isFileURL else { return }
    guard let serverID = Audiobookshelf.shared.authentication.server?.id else { return }

    let relativePath = DownloadStorage.coverPath(serverID: serverID, itemID: itemID)

    Task {
      guard let (data, _) = try? await ImagePipeline.shared.data(for: ImageRequest(url: remoteURL)) else {
        AppLogger.download.error("Failed to fetch cover for item: \(itemID)")
        return
      }

      let destination = DownloadStorage.appGroupContainer.appendingPathComponent(relativePath)
      var directory = destination.deletingLastPathComponent()

      do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)

        try data.write(to: destination, options: .atomic)
      } catch {
        AppLogger.download.error("Failed to store cover for item \(itemID): \(error.localizedDescription)")
        return
      }

      guard let coverFile = URL(string: relativePath),
        Audiobookshelf.shared.authentication.server?.id == serverID  // SIREN
      else { return }

      if let book = try? LocalBook.fetch(bookID: itemID) {
        book.coverFile = coverFile
        try? book.save()
      } else if let episode = try? LocalEpisode.fetch(episodeID: itemID) {
        episode.coverFile = coverFile
        try? episode.save()
      }
    }
  }

  static func removeCover(itemID: String) {
    guard let serverID = Audiobookshelf.shared.authentication.server?.id else { return }

    try? FileManager.default.removeItem(at: DownloadStorage.coverFile(serverID: serverID, itemID: itemID))
  }

  static func backfillMissingCovers() {
    guard Audiobookshelf.shared.libraries.current != nil else { return }
    guard NetworkMonitor.shared.isConnected else { return }

    let books = ((try? LocalBook.fetchAll()) ?? [])
      .filter { $0.coverFile == nil && ($0.isDownloaded || $0.mediaType.contains(.ebook)) }
    let episodes = ((try? LocalEpisode.fetchAll()) ?? [])
      .filter { $0.coverFile == nil && $0.isDownloaded }

    for book in books {
      storeCover(itemID: book.bookID, fallbackURL: nil)
    }

    for episode in episodes {
      storeCover(itemID: episode.episodeID, fallbackURL: nil)
    }
  }
}
