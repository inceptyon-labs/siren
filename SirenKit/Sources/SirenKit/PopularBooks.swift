import Foundation
import Observation

/// Apple Books' top audiobooks, overall and by genre, with each one's Audible listing for its
/// rating, cover and ASIN. Apple's chart feed needs no key and has no ratings. Lists are cached on
/// the device for a day, Audible's listings for 14 days.
@MainActor @Observable
public final class PopularBooks {
  public static let shared = PopularBooks()

  /// A book on one of Apple's lists.
  public struct Entry: Codable, Sendable, Hashable, Identifiable {
    /// Apple's ID for the audiobook.
    public let id: String
    public let title: String
    public let author: String

    /// What to search Audible for when `match` finds nothing.
    @MainActor public var searchText: String { AudibleProducts.searchText(title: title, author: author) }
  }

  public struct Chart: Codable, Sendable {
    /// Best first.
    public let entries: [Entry]
    /// The store the list is from. It isn't the device's when Apple has no list there.
    public let country: String
    let fetched: Date
  }

  /// Apple's audiobook genres, by Apple's ID. Left out: Erotica, and genres whose lists are mostly
  /// old radio interviews and lectures.
  public enum Genre: Int, CaseIterable, Identifiable, Sendable {
    case fiction = 50_000_040
    case mysteries = 50_000_051
    case sciFiFantasy = 50_000_055
    case romance = 50_000_069
    case kidsYoungAdult = 50_000_044
    case classics = 50_000_045
    case comedy = 50_000_046
    case dramaPoetry = 50_000_047
    case lightNovels = 50_000_093
    case nonfiction = 50_000_052
    case biographies = 50_000_042
    case history = 50_000_049
    case business = 50_000_043
    case selfDevelopment = 50_000_056
    case science = 50_000_054
    case religion = 50_000_053
    case sports = 50_000_057
    case travel = 50_000_059

    public var id: Int { rawValue }
  }

  /// Audible's listings found so far, by entry ID.
  public private(set) var products: [String: AudibleProduct] = [:]

  private struct Match: Codable {
    /// Nil when Audible has no listing with that title.
    let product: AudibleProduct?
    let fetched: Date
  }

  private struct Saved: Codable {
    var charts: [String: Chart] = [:]
    var matches: [String: Match] = [:]
  }

  private static let chartAge: TimeInterval = 24 * 3600
  private static let matchAge: TimeInterval = 14 * 24 * 3600
  nonisolated private static let size = 50
  nonisolated private static let erotica = "50000092"

  @ObservationIgnored private var saved = Saved()
  @ObservationIgnored private var pendingSave: Task<Void, Never>?

  private let cacheFile = URL.cachesDirectory.appending(path: "popular-books.json")

  private init() {
    guard let data = try? Data(contentsOf: cacheFile),
      let cached = try? JSONDecoder().decode(Saved.self, from: data)
    else { return }
    let now = Date()
    saved = cached
    saved.matches = cached.matches.filter { now.timeIntervalSince($0.value.fetched) < Self.matchAge }
    products = saved.matches.compactMapValues(\.product)
  }

  // MARK: Lists

  /// The device region's top 50 in a genre, or overall with nil. When Apple has no list there, the
  /// US one. A list over a day old is still returned when Apple can't be reached.
  /// `force` asks Apple again even when the saved list is under a day old.
  public func chart(_ genre: Genre?, force: Bool = false) async throws -> Chart {
    let region = Locale.current.region?.identifier ?? "US"
    let key = "\(region)/\(genre?.rawValue ?? 0)"
    let cached = saved.charts[key]
    if let cached, !force, Date().timeIntervalSince(cached.fetched) < Self.chartAge { return cached }
    do {
      var country = region
      var entries = try await Self.fetch(genre, country: region)
      if entries.isEmpty, region != "US" {
        country = "US"
        entries = try await Self.fetch(genre, country: country)
      }
      guard !entries.isEmpty else { throw URLError(.zeroByteResource) }
      let chart = Chart(entries: entries, country: country, fetched: Date())
      saved.charts[key] = chart
      scheduleSave()
      return chart
    } catch {
      // Read again: another load may have saved a newer one meanwhile.
      if let latest = saved.charts[key], !Task.isCancelled { return latest }
      throw error
    }
  }

  /// Empty when Apple has no audiobook list for the country.
  nonisolated private static func fetch(_ genre: Genre?, country: String) async throws -> [Entry] {
    let path = genre.map { "genre=\($0.rawValue)/" } ?? ""
    guard
      let url = URL(
        string: "https://itunes.apple.com/\(country.lowercased())/rss/topaudiobooks/limit=\(size)/\(path)json"
      )
    else { throw URLError(.badURL) }
    let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20))
    switch (response as? HTTPURLResponse)?.statusCode {
    case 200: break
    case 400, 404: return []  // Not a country Apple has a store in.
    default: throw URLError(.badServerResponse)
    }
    return try JSONDecoder().decode(Feed.self, from: data).feed.entries
      .filter { $0.category?.attributes.id != erotica }
      .map { Entry(id: $0.id.attributes.id, title: $0.name.label, author: $0.artist?.label ?? "") }
  }

  /// Apple's feed: the parts used here.
  struct Feed: Decodable {
    let feed: Body

    struct Body: Decodable {
      let entries: [Item]

      private enum CodingKeys: String, CodingKey { case entry }

      init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Missing with no books, and a lone object with one.
        if !container.contains(.entry) {
          entries = []
        } else if let one = try? container.decode(Item.self, forKey: .entry) {
          entries = [one]
        } else {
          entries = try container.decode([Item].self, forKey: .entry)
        }
      }
    }

    struct Item: Decodable {
      let id: Tagged
      let name: Label
      let artist: Label?
      let category: Tagged?

      private enum CodingKeys: String, CodingKey {
        case id, category
        case name = "im:name"
        case artist = "im:artist"
      }
    }

    struct Label: Decodable { let label: String }

    struct Tagged: Decodable {
      let attributes: Attributes

      struct Attributes: Decodable {
        let id: String

        private enum CodingKeys: String, CodingKey { case id = "im:id" }
      }
    }
  }

  // MARK: Audible

  /// Finds a book on Audible, into `products`. Call it as each row appears, so a list only asks
  /// about the books someone scrolls to. False when Audible couldn't be reached.
  /// True also when Audible has no listing with that title; `products` then has none for it.
  public func match(_ entry: Entry) async -> Bool {
    if let match = saved.matches[entry.id], Date().timeIntervalSince(match.fetched) < Self.matchAge {
      return true
    }
    do {
      let product = try await AudibleProducts.match(title: entry.title, author: entry.author)
      saved.matches[entry.id] = Match(product: product, fetched: Date())
      products[entry.id] = product
      scheduleSave()
      return true
    } catch {
      // Not cached, so the row asks again the next time it appears.
      return false
    }
  }

  /// Takes the Audible book someone picked for an entry that had no match.
  /// Changes nothing when Audible can't be reached or doesn't know the ASIN.
  public func match(_ entry: Entry, asin: String) async {
    guard let product = await AudibleProducts.lookup([asin])?.first else { return }
    saved.matches[entry.id] = Match(product: product, fetched: Date())
    products[entry.id] = product
    scheduleSave()
  }

  /// Saves a second after the last change, so scrolling a list writes the file once or twice.
  private func scheduleSave() {
    pendingSave?.cancel()
    pendingSave = Task {
      try? await Task.sleep(for: .seconds(1))
      guard !Task.isCancelled, let data = try? JSONEncoder().encode(saved) else { return }
      let file = cacheFile
      Task.detached(priority: .utility) { try? data.write(to: file, options: .atomic) }
    }
  }
}
