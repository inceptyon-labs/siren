import API
import Foundation

/// Books, podcasts and the server connection in the form the Watch reads.
enum WatchPayload {
  static func connection(to server: Server?) -> Data? {
    guard let server else { return nil }

    let token: Credentials
    switch server.token {
    case .bearer(let accessToken, _, let expiresAt, _):
      token = .bearer(accessToken: accessToken, refreshToken: "", expiresAt: expiresAt, legacyToken: nil)
    case .legacy, .apiKey:
      token = server.token
    }

    let connection = Connection(
      id: server.id,
      serverURL: server.baseURL,
      token: token,
      customHeaders: server.customHeaders,
      alternativeURL: server.alternativeURL,
      isUsingAlternativeURL: server.isUsingAlternativeURL,
      allowsHTTPFallback: server.allowsHTTPFallback  // SIREN
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return try? encoder.encode(connection)
  }

  static func bookItem(_ book: Book) -> [String: Any] {
    var item: [String: Any] = [
      "id": book.id,
      "title": book.title,
      "duration": book.duration,
    ]
    item["author"] = book.authorName
    item["coverURL"] = compatibleCoverURL(from: book.coverURL())
    return item
  }

  static func episodeItems(_ podcasts: [Podcast]) -> [[String: Any]] {
    podcasts.compactMap { podcast in
      guard let episode = podcast.recentEpisode else { return nil }
      var item: [String: Any] = [
        "id": episode.id,
        "podcastID": podcast.id,
        "title": episode.title,
        "author": podcast.title,
        "duration": episode.duration ?? 0,
      ]
      item["coverURL"] = compatibleCoverURL(from: podcast.coverURL())
      return item
    }
  }

  static func podcastItem(_ podcast: Podcast) -> [String: Any] {
    var item: [String: Any] = [
      "id": podcast.id,
      "title": podcast.title,
    ]
    item["author"] = podcast.author
    item["coverURL"] = compatibleCoverURL(from: podcast.coverURL())
    return item
  }

  static func compatibleCoverURL(from url: URL?) -> String? {
    guard let url = url else { return nil }

    var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    components?.queryItems = [
      URLQueryItem(name: "width", value: "200"),
      URLQueryItem(name: "format", value: "jpeg"),
    ]
    return components?.url?.absoluteString ?? url.absoluteString
  }

  static func chapters(_ chapters: [(title: String, start: Double, end: Double)]?) -> [[String: Any]] {
    (chapters ?? []).enumerated().map { index, chapter in
      [
        "id": index,
        "title": chapter.title,
        "start": chapter.start,
        "end": chapter.end,
      ]
    }
  }
}
