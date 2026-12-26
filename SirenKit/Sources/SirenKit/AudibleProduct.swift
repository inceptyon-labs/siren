import Foundation

/// A book in Audible's catalog.
public struct AudibleProduct: Codable, Sendable, Hashable, Identifiable {
  public let asin: String
  public let title: String
  /// Without translators.
  public let authors: [String]
  public let narrators: [String]
  public let coverURL: URL?
  /// Nil when nobody has rated it.
  public let rating: AudibleRatings.Rating?
  /// `yyyy-MM-dd`.
  public let releaseDate: String?

  public var id: String { asin }
  public var author: String { authors.joined(separator: ", ") }
  public var narrator: String { narrators.joined(separator: ", ") }
}

/// Audible's product lookups.
@MainActor
public enum AudibleProducts {
  /// The response groups that fill in an `AudibleProduct`.
  static let responseGroups = "product_desc,contributors,media,rating,product_attrs"

  /// Up to 50 books by ASIN; nil when Audible couldn't be reached.
  static func lookup(_ asins: [String]) async -> [AudibleProduct]? {
    struct Response: Decodable {
      let products: [Raw]
    }
    guard
      let data = try? await AudibleCatalog.get(
        "catalog/products",
        query: [
          URLQueryItem(name: "asins", value: asins.joined(separator: ",")),
          URLQueryItem(name: "response_groups", value: responseGroups),
        ]
      ),
      let response = try? AudibleCatalog.decoder().decode(Response.self, from: data)
    else { return nil }
    return response.products.compactMap(\.product)
  }

  /// Audible's listing of a book, by title and author; nil when it has none or can't be reached.
  /// The same title wins over one that only starts the same way ("Dune" over "Dune Messiah").
  public static func find(title: String, author: String) async -> AudibleProduct? {
    guard let listings = try? await listings(title: title, author: author) else { return nil }
    if let exact = exactMatch(title: title, in: listings) { return exact }
    let wanted = key(title)
    return listings.originals.first { listing in
      Edition(listing.title) == Edition(title)
        && (key(listing.title).hasPrefix(wanted) || wanted.hasPrefix(key(listing.title)))
    }
  }

  /// Audible's listing with this exact title, give or take a subtitle and what's in brackets; nil
  /// when it has none. Throws when Audible couldn't be reached.
  static func match(title: String, author: String) async throws -> AudibleProduct? {
    exactMatch(title: title, in: try await listings(title: title, author: author))
  }

  /// What to search for when a title has no match: the title without its subtitle and brackets, then
  /// every author. Anything up to "<author>'s" goes too, because "Patrick Stewart Performs Charles
  /// Dickens' A Christmas Carol" finds other recordings.
  static func searchText(title: String, author: String) -> String {
    let authors = author.split(separator: /,|&|\sand\s/).map { $0.trimmingCharacters(in: .whitespaces) }
    var name = withoutSubtitle(withoutBrackets(title))
    for surname in authors.compactMap({ $0.split(separator: " ").last.map(String.init) }) {
      let possessive = NSRegularExpression.escapedPattern(for: surname) + "['’]s?\\s+"
      if let range = name.range(of: possessive, options: [.regularExpression, .caseInsensitive]) {
        name = String(name[range.upperBound...])
        break
      }
    }
    return ([name] + authors).joined(separator: " ")
  }

  private struct Listings {
    var originals: [AudibleProduct] = []
    var translations: [AudibleProduct] = []
  }

  /// The books by this author among the first 10 Audible finds for a title and author.
  private static func listings(title: String, author: String) async throws -> Listings {
    struct Response: Decodable {
      let products: [Raw]
    }
    let firstAuthor = author.split(separator: /,|&|\sand\s/).first.map(String.init) ?? author
    let data = try await AudibleCatalog.get(
      "catalog/products",
      query: [
        URLQueryItem(name: "keywords", value: "\(withoutSubtitle(withoutBrackets(title))) \(firstAuthor)"),
        URLQueryItem(name: "num_results", value: "10"),
        URLQueryItem(name: "products_sort_by", value: "Relevance"),
        URLQueryItem(name: "response_groups", value: responseGroups),
      ]
    )
    let surname = key(firstAuthor.split(separator: " ").last.map(String.init) ?? "")
    var listings = Listings()
    for raw in try AudibleCatalog.decoder().decode(Response.self, from: data).products {
      guard let product = raw.product, surname.isEmpty || key(product.author).contains(surname) else { continue }
      if raw.isTranslation {
        listings.translations.append(product)
      } else {
        listings.originals.append(product)
      }
    }
    return listings
  }

  /// The listing with the same title, the most rated one when there are several. A translation
  /// counts only when no original does.
  private static func exactMatch(title: String, in listings: Listings) -> AudibleProduct? {
    exactMatch(title: title, in: listings.originals) ?? exactMatch(title: title, in: listings.translations)
  }

  /// A dramatization, or one part of a split book, only matches the same.
  static func exactMatch(title: String, in listings: [AudibleProduct]) -> AudibleProduct? {
    let edition = Edition(title)
    let listings = listings.filter { Edition($0.title) == edition }
    func mostRated(_ isMatch: (AudibleProduct) -> Bool) -> AudibleProduct? {
      listings.filter(isMatch).max { ($0.rating?.count ?? 0) < ($1.rating?.count ?? 0) }
    }
    // As written first: brackets can name an edition ("(Full-Cast Edition)").
    for written in [title, withoutSubtitle(title)] {
      if let match = mostRated({ key($0.title) == key(written) }) { return match }
    }
    let bare = withoutBrackets(title)
    return mostRated { listing in
      let other = withoutBrackets(listing.title)
      // The same name, and subtitles that don't disagree.
      return key(withoutSubtitle(other)) == key(withoutSubtitle(bare))
        && (key(other).hasPrefix(key(bare)) || key(bare).hasPrefix(key(other)))
    }
  }

  private struct Edition: Equatable {
    let isDramatized: Bool
    /// 2 in "(2 of 3)".
    let part: Int?

    init(_ title: String) {
      isDramatized = title.localizedCaseInsensitiveContains("dramatized")
      part = title.firstMatch(of: /(\d+) of \d+/).flatMap { Int($0.1) }
    }
  }

  /// Lowercased letters and digits only, without accents, so punctuation and spacing don't matter.
  private static func key(_ text: String) -> String {
    let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    return String(folded.unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init))
  }

  /// Without "(Unabridged)", a series name and the like, unless that's the whole title.
  private static func withoutBrackets(_ title: String) -> String {
    let bare = title.replacing(/\s*[(\[][^)\]]*[)\]]/, with: "")
    return bare.trimmingCharacters(in: .whitespaces).isEmpty ? title : bare
  }

  private static func withoutSubtitle(_ title: String) -> String {
    let name = title.prefix { $0 != ":" }
    return name.isEmpty ? title : String(name)
  }

  /// A product as Audible sends it.
  struct Raw: Decodable {
    struct Person: Decodable { let name: String }

    let asin: String
    let title: String?
    let authors: [Person]?
    let narrators: [Person]?
    let productImages: [String: String]?
    let rating: AudibleCatalog.RawRatings?
    let releaseDate: String?

    var isTranslation: Bool { authors?.contains { Self.isTranslator($0.name) } == true }

    /// "Name — Translator", or "Name - traducteur" in France's store.
    private static func isTranslator(_ name: String) -> Bool {
      name.contains(/[—-] tra(ns|d)/.ignoresCase())
    }

    var product: AudibleProduct? {
      guard let title else { return nil }
      return AudibleProduct(
        asin: asin,
        title: title,
        // Translators and the like come as "Name — Translator".
        authors: authors?.map(\.name).filter { !$0.contains("—") && !Self.isTranslator($0) } ?? [],
        narrators: narrators?.map(\.name) ?? [],
        coverURL: productImages?["500"].flatMap(URL.init(string:)),
        rating: rating?.rating,
        releaseDate: releaseDate
      )
    }
  }
}
