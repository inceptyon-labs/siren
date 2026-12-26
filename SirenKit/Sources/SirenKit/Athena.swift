import API
import Foundation

/// A client for Athena, the household's self-hosted AI companion (`inceptyon-labs/athena`). It
/// picks the listener's next books from their own library and suggests ones to request. Athena
/// holds the AI key; Siren sends the library and the listener's history, signed in with their own
/// Audiobookshelf token, which Athena checks against its Audiobookshelf. Nothing is sent until the
/// listener allows it (see `Sharing`).
public struct Athena: Sendable, Identifiable {
  public let url: URL

  public var id: URL { url }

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

  /// The household's Athena, set in Connections or brought by an invite.
  public static var saved: Athena? {
    UserDefaults.standard.string(forKey: urlKey).flatMap(URL.init(string:)).map(Athena.init(url:))
  }

  /// Saves or removes the address. Everyone is asked again about a new or removed one.
  public static func save(_ url: URL?) {
    if url != saved?.url {
      let defaults = UserDefaults.standard
      for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(sharingPrefix) {
        defaults.removeObject(forKey: key)
      }
    }
    if let url {
      UserDefaults.standard.set(url.absoluteString, forKey: urlKey)
    } else {
      UserDefaults.standard.removeObject(forKey: urlKey)
    }
  }

  // MARK: Permission

  /// One listener's answer about sharing with an Athena and the AI service it used at the time.
  public struct Sharing: Codable, Sendable, Equatable {
    public let url: URL
    /// The AI service Athena reported, or nil when it didn't say.
    public let provider: String?
    public let isAllowed: Bool
  }

  private static let sharingPrefix = "siren.athena.sharing."

  /// What this profile (its server ID) answered about this Athena; nil until it's asked.
  public func sharing(for profileID: String) -> Sharing? {
    guard let data = UserDefaults.standard.data(forKey: Self.sharingPrefix + profileID),
      let answer = try? JSONDecoder().decode(Sharing.self, from: data), answer.url == url
    else { return nil }
    return answer
  }

  /// Saves this profile's answer on this device, for this Athena and `provider`.
  public func saveSharing(_ isAllowed: Bool, provider: String?, for profileID: String) {
    let answer = Sharing(url: url, provider: provider, isAllowed: isAllowed)
    UserDefaults.standard.set(try? JSONEncoder().encode(answer), forKey: Self.sharingPrefix + profileID)
  }

  /// The listener hasn't allowed sharing with this Athena and the AI service it uses now.
  public struct PermissionNeeded: Error {}

  // MARK: Calls

  public struct Health: Decodable, Sendable {
    /// `athena` when it is one.
    public let service: String?
    /// Audiobookshelf connected and an AI model set up.
    public let books: Bool?
    /// The AI service that answers: `anthropic`, `openai`, `gemini`, `xai`, `deepseek` or `local`.
    public let provider: String?

    /// The AI service's company; nil for a local model, or when Athena doesn't say.
    public var providerName: String? {
      switch provider {
      case "anthropic": "Anthropic"
      case "openai": "OpenAI"
      case "gemini": "Google"
      case "xai": "xAI"
      case "deepseek": "DeepSeek"
      case "local": nil
      default: provider
      }
    }
  }

  /// An HTTP answer other than 200, or a 401 made here when the profile isn't the one signed in.
  public struct Failure: LocalizedError, Sendable {
    public let status: Int
    public let message: String?

    public var errorDescription: String? {
      if let message, !message.isEmpty { return message }
      return String(localized: "Athena returned an error (\(status)).")
    }
  }

  /// Whether this address is an Athena that answers book picks (`GET /healthz`).
  /// Sends no sign-in. Any 200 answer that decodes is returned, so check `service` and `books`.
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
    /// Audible's average, out of 5.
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

    /// What to look for, in the listener's words; empty to pick by taste.
    public var request: String
    /// How many of `books` to pick.
    public var count: Int
    public var books: [BookLine]
    public var taste: Taste
    /// Book IDs to leave out of the picks.
    public var exclude: [String]
    /// How many books outside the library to suggest, at most 12.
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

  /// Picks and suggestions for a profile (`POST /v1/books`), if it's still the one signed in. Asks
  /// Athena which AI service it uses first, and throws `PermissionNeeded` without sending anything
  /// unless the listener allowed that one. Getting ready takes a while, so permission, the profile
  /// and `maySend` are checked again right before sending.
  @MainActor
  public func books(
    _ body: Request,
    for profileID: String,
    maySend: @MainActor () -> Bool
  ) async throws -> Answer {
    let provider = try await health().provider
    guard let sharing = sharing(for: profileID), sharing.isAllowed else { throw PermissionNeeded() }
    guard sharing.provider == provider else {
      // Their yes was for another AI service, so it no longer counts.
      UserDefaults.standard.removeObject(forKey: Self.sharingPrefix + profileID)
      throw PermissionNeeded()
    }
    guard let server = Audiobookshelf.shared.authentication.server, server.id == profileID else {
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

    try Task.checkCancellation()
    guard let latest = self.sharing(for: profileID), latest.isAllowed, latest.provider == provider,
      Audiobookshelf.shared.authentication.server?.id == profileID, maySend()
    else { throw PermissionNeeded() }
    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else {
      struct ErrorBody: Decodable { let error: String? }
      throw Failure(status: status, message: (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error)
    }
    return try JSONDecoder().decode(Answer.self, from: data)
  }
}
