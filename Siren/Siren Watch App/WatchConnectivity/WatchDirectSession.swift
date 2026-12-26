import API
import Foundation
import OSLog

/// Starts a session with the server from the Watch itself, for when the iPhone can't be reached.
enum WatchDirectSession {
  private struct Source {
    let libraryItem: PlaySession.LibraryItem
    let sessionID: String?
    let tracks: [AudioTrack]?
    let currentTime: Double?
  }

  private struct Details {
    let title: String
    let authorName: String?
    let coverURL: URL?
    let duration: Double
    let chapters: [WatchChapter]
    let tracks: [AudioTrack]
  }

  static func start(for book: WatchBook, forDownload: Bool, serverID: String?) async -> WatchBook? {
    let audiobookshelf = Audiobookshelf.shared
    guard let server = audiobookshelf.authentication.server,
      WatchListening.belongs(serverID, to: server.id)  // SIREN
    else { return nil }

    AppLogger.watchConnectivity.info("Starting direct session for \(book.id), forDownload=\(forDownload)")

    do {
      let source = try await fetchSource(for: book, forDownload: forDownload)
      guard let details = details(of: source.libraryItem, for: book) else { return nil }

      let tracks = (source.tracks ?? details.tracks).map { audioTrack in
        WatchTrack(
          index: audioTrack.index,
          duration: audioTrack.duration,
          size: audioTrack.metadata?.size,
          ext: audioTrack.metadata?.ext,
          url: trackURL(itemID: book.itemID, audioTrack: audioTrack, sessionID: source.sessionID, server: server),
          relativePath: nil
        )
      }

      return WatchBook(
        id: book.id,
        podcastID: book.podcastID,
        sessionID: source.sessionID,
        serverID: server.id,  // SIREN
        title: details.title,
        authorName: details.authorName,
        coverURL: details.coverURL?.appending(queryItems: [URLQueryItem(name: "width", value: "200")]),
        duration: details.duration,
        chapters: details.chapters,
        tracks: tracks,
        currentTime: WatchPositionStore.shared.position(of: book.id, for: server.id) ?? source.currentTime ?? 0
      )
    } catch {
      AppLogger.watchConnectivity.error("Failed to start direct session: \(error)")
      return nil
    }
  }

  private static func fetchSource(for book: WatchBook, forDownload: Bool) async throws -> Source {
    let audiobookshelf = Audiobookshelf.shared

    if forDownload {
      let libraryItem: PlaySession.LibraryItem
      if let podcastID = book.podcastID {
        libraryItem = .podcast(try await audiobookshelf.podcasts.fetch(id: podcastID))
      } else {
        libraryItem = .book(try await audiobookshelf.books.fetch(id: book.id))
      }
      return Source(libraryItem: libraryItem, sessionID: nil, tracks: nil, currentTime: nil)
    } else {
      let playSession = try await audiobookshelf.sessions.start(
        itemID: book.itemID,
        episodeID: book.podcastID == nil ? nil : book.id,
        forceTranscode: true,
        sessionType: .watch,
        timeout: 30
      )
      return Source(
        libraryItem: playSession.libraryItem,
        sessionID: playSession.id,
        tracks: playSession.audioTracks,
        currentTime: playSession.currentTime
      )
    }
  }

  private static func details(of libraryItem: PlaySession.LibraryItem, for book: WatchBook) -> Details? {
    switch libraryItem {
    case .book(let item):
      return Details(
        title: item.title,
        authorName: item.authorName,
        coverURL: item.coverURL(),
        duration: item.duration,
        chapters: item.chapters?.enumerated().map { index, chapter in
          WatchChapter(id: index, title: chapter.title, start: chapter.start, end: chapter.end)
        } ?? [],
        tracks: item.tracks ?? []
      )
    case .podcast(let podcast):
      guard let episode = podcast.media.episodes?.first(where: { $0.id == book.id }) else { return nil }
      return Details(
        title: episode.title,
        authorName: podcast.title,
        coverURL: podcast.coverURL(),
        duration: episode.duration ?? 0,
        chapters: episode.chapters?.enumerated().map { index, chapter in
          WatchChapter(id: index, title: chapter.title, start: chapter.start, end: chapter.end)
        } ?? [],
        tracks: episode.audioTrack.map { [$0] } ?? []
      )
    }
  }

  private static func trackURL(itemID: String, audioTrack: AudioTrack, sessionID: String?, server: Server) -> URL? {
    if let sessionID {
      return server.activeURL.appendingPathComponent("public/session/\(sessionID)/track/\(audioTrack.index)")
    }

    guard let ino = audioTrack.ino else { return nil }

    let token: String
    switch server.token {
    case .legacy(let value), .apiKey(let value):
      token = value
    case .bearer(let accessToken, _, _, _):
      token = accessToken
    }

    return server.activeURL
      .appendingPathComponent("api/items/\(itemID)/file/\(ino)/download")
      .appending(queryItems: [URLQueryItem(name: "token", value: token)])
  }
}
