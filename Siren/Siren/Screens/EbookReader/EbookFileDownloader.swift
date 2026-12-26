import API
import Combine
import Foundation
import Logging
import Models

/// Downloads the reader's ebook, and deletes a temporary copy when the reader closes.
final class EbookFileDownloader {
  enum DownloadError: Error {
    case downloadFailed
  }

  private var temporaryFileURL: URL?

  func downloadEbook(_ book: Book) async throws -> URL {
    DownloadManager.shared.startDownload(book, kind: .ebook)

    for await _ in DownloadManager.shared.$downloadStates.values {
      if let path = (try? LocalBook.fetch(bookID: book.id))?.ebookLocalPath {
        return path
      }

      let request = try? DownloadRequest.fetch(itemID: book.id)

      guard let request, !request.hasFailed else {
        throw DownloadError.downloadFailed
      }
    }

    throw DownloadError.downloadFailed
  }

  func downloadTemporaryFile(from url: URL) async throws -> URL {
    var request = URLRequest(url: url)
    for (key, value) in Audiobookshelf.shared.authentication.server?.customHeaders ?? [:] {
      request.setValue(value, forHTTPHeaderField: key)
    }

    let (tempURL, response) = try await URLSession.shared.download(for: request)

    // The reader closed, so nothing would delete the copy.
    guard !Task.isCancelled else {
      try? FileManager.default.removeItem(at: tempURL)
      throw CancellationError()
    }

    if let httpResponse = response as? HTTPURLResponse, !(200...299).contains(httpResponse.statusCode) {
      try? FileManager.default.removeItem(at: tempURL)
      throw DownloadError.downloadFailed
    }

    let tempDirectory = FileManager.default.temporaryDirectory
    let fileName = url.lastPathComponent.safePathComponent  // SIREN: a server id, not a path
    let destinationURL = tempDirectory.appendingPathComponent(fileName)

    if FileManager.default.fileExists(atPath: destinationURL.path) {
      try FileManager.default.removeItem(at: destinationURL)
    }

    try FileManager.default.moveItem(at: tempURL, to: destinationURL)

    temporaryFileURL = destinationURL
    return destinationURL
  }

  func cleanupTemporaryFile() {
    guard let tempURL = temporaryFileURL else { return }

    do {
      if FileManager.default.fileExists(atPath: tempURL.path) {
        try FileManager.default.removeItem(at: tempURL)
        AppLogger.viewModel.info("Cleaned up temporary ebook file")
      }
    } catch {
      AppLogger.viewModel.error("Failed to cleanup temporary file: \(error)")
    }

    temporaryFileURL = nil
  }
}
