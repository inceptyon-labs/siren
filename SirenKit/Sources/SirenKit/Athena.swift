import API
import Foundation

/// A client for Athena, the household's self-hosted AI companion (`inceptyon-labs/athena`). It
/// picks the listener's next books from their own library and suggests ones to request. Athena
/// holds the AI key; Siren sends the library and the listener's history, signed in with their own
/// Audiobookshelf token, which Athena checks against its Audiobookshelf.
public struct Athena: Sendable {
  public let url: URL

  public init(url: URL) {
    self.url = url
  }

  /// Athena on the same machine as the Audiobookshelf server, on its default port.
  public static func suggestedURL(near server: URL) -> URL? {
    guard var components = URLComponents(url: server, resolvingAgainstBaseURL: false) else { return nil }
    components.port = 8800
    components.path = ""
    components.query = nil
    return components.url
  }

  // MARK: Saved address

  private static let urlKey = "siren.athena.url"

  /// The household's Athena, set in Book Requests or brought by an invite.
  public static var saved: Athena? {
    UserDefaults.standard.string(forKey: urlKey).flatMap(URL.init(string:)).map(Athena.init(url:))
  }

  public static func save(_ url: URL?) {
    if let url {
      UserDefaults.standard.set(url.absoluteString, forKey: urlKey)
    } else {
      UserDefaults.standard.removeObject(forKey: urlKey)
    }
  }

  // MARK: Calls

  public struct Health: Decodable, Sendable {
    public let service: String?
    /// Audiobookshelf connected and an AI model set up.
    public let books: Bool?
  }

  public struct Failure: LocalizedError, Sendable {
    public let status: Int
    public let message: String?

    public var errorDescription: String? {
      if let message, !message.isEmpty { return message }
      return String(localized: "Athena returned an error (\(status)).")
    }
  }

  /// Whether this address is an Athena that answers book picks (`GET /healthz`).
  public func health() async throws -> Health {
    var request = URLRequest(url: url.appending(path: "healthz"), timeoutInterval: 10)
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else { throw Failure(status: status, message: nil) }
    return try JSONDecoder().decode(Health.self, from: data)
  }

  public struct BookLine: Encodable, Sendable {
    public enum Status: String, Encodable, Sendable { case finished, listening, unstarted }

    public let id: String
    public let title: String
    public var author: String?
    public var narrator: String?
    public var series: String?
    public var genres: [String]?
    public var hours: Double?
    public var year: Int?
    public var rating: Double?
    public var status: Status?
    public var liked: Bool?

    public init(id: String, title: String) {
      self.id = id
      self.title = title
    }
  }

  public struct Request: Encodable, Sendable {
    public struct Taste: Encodable, Sendable {
      public var liked: [String]
      public var finished: [String]
      public var listening: [String]

      public init(liked: [String], finished: [String], listening: [String]) {
        self.liked = liked
        self.finished = finished
        self.listening = listening
      }
    }

    public var request: String
    public var count: Int
    public var books: [BookLine]
    public var taste: Taste
    public var exclude: [String]
    public var suggest: Int

    public init(
      request: String = "",
      count: Int,
      books: [BookLine],
      taste: Taste,
      exclude: [String] = [],
      suggest: Int
    ) {
      self.request = request
      self.count = count
      self.books = books
      self.taste = taste
      self.exclude = exclude
      self.suggest = suggest
    }
  }

  public struct Answer: Codable, Sendable {
    public struct Pick: Codable, Sendable, Hashable {
      public let id: String
      public let reason: String
    }

    public struct Suggestion: Codable, Sendable, Hashable {
      public let title: String
      public let author: String
      public let year: Int?
      public let reason: String
    }

    public let picks: [Pick]
    public let suggestions: [Suggestion]
  }

  /// Picks and suggestions for the signed-in listener (`POST /v1/books`).
  @MainActor
  public func books(_ body: Request) async throws -> Answer {
    guard let server = Audiobookshelf.shared.authentication.server else {
      throw Failure(status: 401, message: String(localized: "Sign in to Audiobookshelf first."))
    }
    let token: String
    switch try await server.freshToken {
    case .legacy(let value): token = value
    case .bearer(let accessToken, _, _, _): token = accessToken
    case .apiKey(let key): token = key
    }

    var request = URLRequest(url: url.appending(path: "v1/books"), timeoutInterval: 90)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue(token, forHTTPHeaderField: "X-Audiobookshelf-Token")
    request.httpBody = try JSONEncoder().encode(body)

    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else {
      struct ErrorBody: Decodable { let error: String? }
      throw Failure(status: status, message: (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error)
    }
    return try JSONDecoder().decode(Answer.self, from: data)
  }
}
