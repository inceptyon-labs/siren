import Foundation

struct DownloadStatus: Equatable {
  let downloaded: [String]
  let queued: [String]

  static var current: DownloadStatus {
    let books = LocalBookStorage.shared.books
    return DownloadStatus(
      downloaded: books.filter { $0.isDownloaded }.map { $0.id },
      queued: books.filter { !$0.isDownloaded }.map { $0.id }
    )
  }
}
