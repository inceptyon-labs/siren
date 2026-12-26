import API
import Foundation
import Logging
import Models

/// A book or an episode with the tracks the Watch plays or downloads, fetched with the active sign-in.
enum WatchSessionPayload {
  private struct Source {
    let libraryItem: PlaySession.LibraryItem
    let sessionID: String?
    let tracks: [AudioTrack]?
    let currentTime: Double?
  }

  static func make(
    bookID: String,
    podcastID: String?,
    forDownload: Bool
  ) async throws -> [String: Any] {
    guard let serverURL = Audiobookshelf.shared.authentication.serverURL else {
      throw NSError(
        domain: "WatchConnectivity",
        code: -1,
        userInfo: [NSLocalizedDescriptionKey: "No server URL"]
      )
    }

    let serverID = WatchSignIn.activeServerID  // SIREN
    let source = try await fetchSource(bookID: bookID, podcastID: podcastID, forDownload: forDownload)
    var (payload, itemTracks) = try describe(source.libraryItem, bookID: bookID)

    // SIREN: the requests above were made with the sign-in that was active then
    guard let token = Audiobookshelf.shared.authentication.server?.token, WatchSignIn.activeServerID == serverID else {
      throw NSError(
        domain: "WatchConnectivity",
        code: -1,
        userInfo: [NSLocalizedDescriptionKey: "No server URL or token"]
      )
    }

    let tracks: [[String: Any]] = (source.tracks ?? itemTracks).map { audioTrack in
      let trackURL = trackURL(
        of: audioTrack,
        itemID: podcastID ?? bookID,
        sessionID: source.sessionID,
        forDownload: forDownload,
        serverURL: serverURL,
        token: token
      )

      return [
        "index": audioTrack.index,
        "duration": audioTrack.duration,
        "size": audioTrack.metadata?.size ?? 0,
        "ext": audioTrack.metadata?.ext ?? "",
        "url": trackURL,
      ]
    }

    if let sessionID = source.sessionID {
      AppLogger.watchConnectivity.info(
        "Created session \(sessionID) for book \(bookID), forDownload=\(forDownload)"
      )
    } else {
      AppLogger.watchConnectivity.info(
        "Fetched book \(bookID) for download, forDownload=\(forDownload)"
      )
    }

    payload["id"] = bookID
    payload["sessionID"] = source.sessionID ?? ""
    payload["serverID"] = serverID  // SIREN
    payload["currentTime"] = source.currentTime
    payload["tracks"] = tracks
    return payload
  }

  private static func fetchSource(bookID: String, podcastID: String?, forDownload: Bool) async throws -> Source {
    if forDownload {
      let libraryItem: PlaySession.LibraryItem
      if let podcastID {
        libraryItem = .podcast(try await Audiobookshelf.shared.podcasts.fetch(id: podcastID))
      } else {
        libraryItem = .book(try await Audiobookshelf.shared.books.fetch(id: bookID))
      }
      return Source(libraryItem: libraryItem, sessionID: nil, tracks: nil, currentTime: nil)
    } else {
      let playSession = try await Audiobookshelf.shared.sessions.start(
        itemID: podcastID ?? bookID,
        episodeID: podcastID == nil ? nil : bookID,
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

  private static func describe(
    _ libraryItem: PlaySession.LibraryItem,
    bookID: String
  ) throws -> (payload: [String: Any], tracks: [AudioTrack]) {
    let payload: [String: Any]
    let itemTracks: [AudioTrack]

    switch libraryItem {
    case .book(let book):
      itemTracks = book.tracks ?? []
      payload = [
        "title": book.title,
        "authorName": book.authorName ?? "",
        "coverURL": WatchPayload.compatibleCoverURL(from: book.coverURL()) ?? "",
        "duration": book.duration,
        "chapters": WatchPayload.chapters(book.chapters?.map { ($0.title, $0.start, $0.end) }),
      ]
    case .podcast(let podcast):
      guard let episode = podcast.media.episodes?.first(where: { $0.id == bookID }) else {
        throw NSError(
          domain: "WatchConnectivity",
          code: -1,
          userInfo: [NSLocalizedDescriptionKey: "Episode not found"]
        )
      }
      itemTracks = episode.audioTrack.map { [$0] } ?? []
      payload = [
        "podcastID": podcast.id,
        "title": episode.title,
        "authorName": podcast.title,
        "coverURL": WatchPayload.compatibleCoverURL(from: podcast.coverURL()) ?? "",
        "duration": episode.duration ?? 0,
        "chapters": WatchPayload.chapters(episode.chapters?.map { ($0.title, $0.start, $0.end) }),
      ]
    }

    return (payload, itemTracks)
  }

  private static func trackURL(
    of audioTrack: AudioTrack,
    itemID: String,
    sessionID: String?,
    forDownload: Bool,
    serverURL: URL,
    token: Credentials
  ) -> String {
    if forDownload, let ino = audioTrack.ino {
      var url = serverURL.appendingPathComponent("api/items/\(itemID)/file/\(ino)/download")
      switch token {
      case .legacy(let tokenValue):
        url.append(queryItems: [URLQueryItem(name: "token", value: tokenValue)])
      case .bearer(let accessToken, _, _, _):
        url.append(queryItems: [URLQueryItem(name: "token", value: accessToken)])
      case .apiKey(let key):
        url.append(queryItems: [URLQueryItem(name: "token", value: key)])
      }
      return url.absoluteString
    } else if let sessionID = sessionID {
      let baseURLString = serverURL.absoluteString.trimmingCharacters(
        in: CharacterSet(charactersIn: "/")
      )
      return "\(baseURLString)/public/session/\(sessionID)/track/\(audioTrack.index)"
    } else {
      return ""
    }
  }
}
