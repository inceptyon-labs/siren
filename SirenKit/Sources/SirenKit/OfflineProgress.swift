import API
import Foundation
import Models

/// Sends reading progress and finished marks that were made while the server couldn't be reached.
/// Listening time isn't here: it's kept in playback sessions, which upload themselves.
@MainActor
public enum OfflineProgress {
  /// What the server is told about one book or episode. Fields the row doesn't have stay nil, so
  /// they don't overwrite anything.
  struct Update: Equatable {
    /// The book's id, or `podcast/episode`.
    let path: String
    var currentTime: TimeInterval?
    var duration: TimeInterval?
    var ebookProgress: Double?
    var ebookLocation: String?
    var isFinished: Bool?

    @MainActor
    init?(_ row: MediaProgress) {
      if let episode = try? LocalEpisode.fetch(episodeID: row.bookID) {
        guard let podcastID = episode.podcast?.podcastID else { return nil }
        path = "\(podcastID)/\(row.bookID)"
      } else {
        path = row.bookID
      }
      // A book only read, never played, has an infinite duration. A row the server already has (it gave
      // the row its id) leaves the position out, because the server's can be newer.
      if row.id == nil, row.currentTime > 0, row.duration > 0, row.duration.isFinite {
        currentTime = row.currentTime
        duration = row.duration
      }
      if let progress = row.ebookProgress, progress > 0 {
        ebookProgress = progress
        ebookLocation = row.ebookLocation
      }
      if row.isFinished { isFinished = true }
      guard currentTime != nil || ebookProgress != nil || isFinished != nil else { return nil }
    }
  }

  /// Items the server said it doesn't have. They aren't sent again until the next launch.
  private static var refused: Set<String> = []

  /// Sends the rows `MediaProgress.syncFromAPI` returned. One that fails stays on the device and is
  /// returned again by the next sync.
  /// Stops if the active profile changes. An item the server answers 404 for is skipped until the next launch.
  @discardableResult
  public static func send(_ rows: [MediaProgress]) -> Task<Void, Never> {
    send(rows) {
      try await Audiobookshelf.shared.progress.update(
        bookID: $0.path,
        currentTime: $0.currentTime,
        duration: $0.duration,
        ebookProgress: $0.ebookProgress,
        ebookLocation: $0.ebookLocation,
        isFinished: $0.isFinished
      )
    }
  }

  static func send(
    _ rows: [MediaProgress],
    using upload: @escaping @MainActor (Update) async throws -> Void
  ) -> Task<Void, Never> {
    let updates = rows.compactMap(Update.init)
    let serverID = ModelContextProvider.shared.activeServerID
    return Task {
      for update in updates {
        // After a profile switch the rest would go to the other account.
        guard ModelContextProvider.shared.activeServerID == serverID else { return }
        let key = "\(serverID ?? "")/\(update.path)"
        guard !refused.contains(key) else { continue }
        do {
          try await upload(update)
        } catch NetworkError.httpError(statusCode: 404, _) {
          refused.insert(key)
        } catch {
          continue
        }
      }
    }
  }
}
