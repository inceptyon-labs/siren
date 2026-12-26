import API
import Foundation
import Models

/// One file of a download: where it comes from, where it goes, and its transfer.
struct DownloadFile {
  var request: URLRequest
  let expectedSize: Int64
  let relativePath: String
  let destination: URL
  var attempt: Int = 0
  var task: URLSessionDownloadTask?
}

/// The item being downloaded: the files still to come and how much has arrived.
final class ActiveDownload {
  let itemID: String
  let kind: DownloadRequest.Kind
  let podcastID: String?
  let priority: Float
  let totalBytes: Int64
  let serverID: String?  // SIREN: the profile it's for, which may no longer be the active one
  var files: [String: DownloadFile]
  var bytesWritten: [String: Int64] = [:]
  var bytesCompleted: Int64

  init(
    itemID: String,
    kind: DownloadRequest.Kind,
    podcastID: String?,
    priority: Float,
    files: [String: DownloadFile],
    bytesCompleted: Int64,
    totalBytes: Int64
  ) {
    self.itemID = itemID
    self.kind = kind
    self.podcastID = podcastID
    self.priority = priority
    self.files = files
    self.bytesCompleted = bytesCompleted
    self.totalBytes = totalBytes
    self.serverID = files.keys.first?.split(separator: "/").first.map(String.init)  // SIREN
  }

  // SIREN
  var isForActiveProfile: Bool { serverID == Audiobookshelf.shared.authentication.server?.id }

  var progress: Double {
    guard totalBytes > 0 else { return 0 }
    let downloaded = bytesCompleted + bytesWritten.values.reduce(0, +)
    return min(Double(downloaded) / Double(totalBytes), 1.0)
  }
}
