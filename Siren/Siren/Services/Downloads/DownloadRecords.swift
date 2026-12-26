import API
import Foundation
import Logging
import Models
import SwiftData

/// Reads and writes what the active profile's database says about downloads.
enum DownloadRecords {
  static func persistedState(for id: String) -> DownloadManager.DownloadState {
    if let book = try? LocalBook.fetch(bookID: id), book.isDownloaded {
      return .downloaded
    }
    if let episode = try? LocalEpisode.fetch(episodeID: id), episode.isDownloaded {
      return .downloaded
    }
    if let request = try? DownloadRequest.fetch(itemID: id), !request.hasFailed {
      return .downloading(progress: 0)
    }
    return .notDownloaded
  }

  static func registerDownloadedFile(relativePath: String) {
    let components = relativePath.split(separator: "/").map(String.init)
    guard components.count >= 4 else { return }
    guard components[0] == Audiobookshelf.shared.authentication.server?.id else { return }

    switch components[1] {
    case "audiobooks":
      guard
        let book = try? LocalBook.fetch(bookID: components[2]),
        let index = Int(components[3].split(separator: ".").first ?? ""),
        let track = book.tracks.first(where: { $0.index == index }),
        track.relativePath == nil
      else { return }
      track.relativePath = URL(string: relativePath)
      logFailedSave(to: AppLogger.download) { try book.save() }  // SIREN

    case "ebooks":
      guard
        let book = try? LocalBook.fetch(bookID: components[2]),
        book.ebookFile == nil
      else { return }
      book.ebookFile = URL(string: relativePath)
      logFailedSave(to: AppLogger.download) { try book.save() }  // SIREN

    case "episodes" where components.count == 5:
      guard
        let episode = try? LocalEpisode.fetch(episodeID: components[3]),
        let track = episode.track,
        track.relativePath == nil
      else { return }
      track.relativePath = URL(string: relativePath)
      logFailedSave(to: AppLogger.download) { try episode.save() }  // SIREN

    default:
      break
    }
  }

  static func reapRequestIfSatisfied(for itemID: String) {
    guard
      let request = try? DownloadRequest.fetch(itemID: itemID),
      isRequestSatisfied(itemID: itemID, kind: request.kind)
    else { return }
    stampDownloadDate(for: itemID)
    try? request.delete()
  }

  static func isRequestSatisfied(itemID: String, kind: DownloadRequest.Kind) -> Bool {
    switch kind {
    case .book:
      return (try? LocalBook.fetch(bookID: itemID))?.isDownloaded == true
    case .ebook:
      return (try? LocalBook.fetch(bookID: itemID))?.ebookFile != nil
    case .episode:
      return (try? LocalEpisode.fetch(episodeID: itemID))?.isDownloaded == true
    }
  }

  static func deleteRequest(for itemID: String) {
    guard let request = try? DownloadRequest.fetch(itemID: itemID) else { return }
    logFailedSave(to: AppLogger.download) { try request.delete() }  // SIREN
  }

  static func stampDownloadDate(for itemID: String) {
    if let book = try? LocalBook.fetch(bookID: itemID) {
      book.downloadedAt = Date()
      try? book.save()
    } else if let episode = try? LocalEpisode.fetch(episodeID: itemID) {
      episode.downloadedAt = Date()
      try? episode.save()
    }
  }

  static func backfillDownloadDates() {
    guard ModelContextProvider.shared.activeServerID != nil else { return }

    let books = ((try? LocalBook.fetchAll()) ?? [])
      .filter { $0.downloadedAt == nil && ($0.isDownloaded || $0.mediaType.contains(.ebook)) }
    let episodes = ((try? LocalEpisode.fetchAll()) ?? [])
      .filter { $0.downloadedAt == nil && $0.isDownloaded }

    for book in books {
      guard
        let fileURL = book.orderedTracks.first?.localPath ?? book.ebookLocalPath,
        let date = try? fileURL.resourceValues(forKeys: [.creationDateKey]).creationDate
      else { continue }

      book.downloadedAt = date
    }

    for episode in episodes {
      guard
        let fileURL = episode.track?.localPath,
        let date = try? fileURL.resourceValues(forKeys: [.creationDateKey]).creationDate
      else { continue }

      episode.downloadedAt = date
    }

    try? ModelContextProvider.shared.context.save()
  }
}
