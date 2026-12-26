import API
import Foundation
import Models

/// Where downloads are kept in the app group container, and the room they take.
enum DownloadStorage {
  nonisolated static let appGroupIdentifier = "group.com.inceptyon.siren"  // SIREN: Siren identifiers

  nonisolated static let appGroupContainer: URL = {
    guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) else {
      fatalError("App group container '\(appGroupIdentifier)' not configured")
    }
    return url
  }()

  // SIREN: ids come from the server, so each is reduced to one safe folder name (UUIDs pass unchanged)
  nonisolated static func audiobookPath(serverID: String, bookID: String) -> String {
    "\(serverID)/audiobooks/\(bookID.safePathComponent)"
  }

  nonisolated static func ebookPath(serverID: String, bookID: String) -> String {
    "\(serverID)/ebooks/\(bookID.safePathComponent)"
  }

  nonisolated static func narrationPath(serverID: String, bookID: String) -> String {
    "\(serverID)/narration/\(bookID.safePathComponent)"
  }

  nonisolated static func episodePath(serverID: String, podcastID: String, episodeID: String) -> String {
    "\(serverID)/episodes/\(podcastID.safePathComponent)/\(episodeID.safePathComponent)"
  }

  nonisolated static func coverPath(serverID: String, itemID: String) -> String {
    "\(serverID)/covers/\(itemID.safePathComponent).jpg"
  }

  nonisolated static func audiobookDirectory(serverID: String, bookID: String) -> URL {
    appGroupContainer.appendingPathComponent(audiobookPath(serverID: serverID, bookID: bookID))
  }

  nonisolated static func ebookDirectory(serverID: String, bookID: String) -> URL {
    appGroupContainer.appendingPathComponent(ebookPath(serverID: serverID, bookID: bookID))
  }

  nonisolated static func narrationDirectory(serverID: String, bookID: String) -> URL {
    appGroupContainer.appendingPathComponent(narrationPath(serverID: serverID, bookID: bookID))
  }

  nonisolated static func episodeDirectory(serverID: String, podcastID: String, episodeID: String) -> URL {
    appGroupContainer.appendingPathComponent(
      episodePath(serverID: serverID, podcastID: podcastID, episodeID: episodeID)
    )
  }

  nonisolated static func coverFile(serverID: String, itemID: String) -> URL {
    appGroupContainer.appendingPathComponent(coverPath(serverID: serverID, itemID: itemID))
  }

  nonisolated static func itemID(fromRelativePath path: String) -> String? {
    let components = path.split(separator: "/").map(String.init)
    guard components.count >= 4 else { return nil }
    switch components[1] {
    case "audiobooks", "ebooks": return components[2]
    case "episodes" where components.count == 5: return components[3]
    default: return nil
    }
  }

  private static func directories(
    itemID: String,
    kind: DownloadRequest.Kind,
    podcastID: String?
  ) -> [URL] {
    guard let serverID = Audiobookshelf.shared.authentication.server?.id else { return [] }

    switch kind {
    case .book:
      return [
        audiobookDirectory(serverID: serverID, bookID: itemID),
        ebookDirectory(serverID: serverID, bookID: itemID),
      ]
    case .ebook:
      return [ebookDirectory(serverID: serverID, bookID: itemID)]
    case .episode:
      guard let podcastID else { return [] }
      return [episodeDirectory(serverID: serverID, podcastID: podcastID, episodeID: itemID)]
    }
  }

  static func downloadedBytes(
    itemID: String,
    kind: DownloadRequest.Kind,
    podcastID: String?
  ) -> Int64 {
    directories(itemID: itemID, kind: kind, podcastID: podcastID)
      .reduce(Int64(0)) { $0 + $1.directorySize }
  }

  static func downloadedFraction(
    itemID: String,
    kind: DownloadRequest.Kind,
    podcastID: String?,
    size: Int64
  ) -> Double {
    guard size > 0 else { return 0 }
    let bytes = downloadedBytes(itemID: itemID, kind: kind, podcastID: podcastID)
    return min(Double(bytes) / Double(size), 1.0)
  }

  static func prepareDownloadDirectory(_ url: URL) throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

    var parent = url.deletingLastPathComponent()
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? parent.setResourceValues(values)
  }

  static func hasEnoughSpace(for bytes: Int64) -> Bool {
    let values = try? appGroupContainer.resourceValues(
      forKeys: [.volumeAvailableCapacityForImportantUsageKey]
    )
    guard let available = values?.volumeAvailableCapacityForImportantUsage else { return true }
    return bytes <= available
  }

  static func diskSize(of url: URL) -> Int64 {
    let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes?[.size] as? Int64) ?? 0
  }
}
