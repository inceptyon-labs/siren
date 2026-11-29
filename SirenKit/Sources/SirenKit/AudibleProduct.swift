import Foundation

/// A book in Audible's catalog.
public struct AudibleProduct: Codable, Sendable, Hashable, Identifiable {
  public let asin: String
  public let title: String
  public let authors: [String]
  public let narrators: [String]
  public let coverURL: URL?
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

  /// The book Audible lists first for a title and author; nil when it has none or can't be
  /// reached. A translation, or one whose title doesn't start the same way, doesn't count.
  public static func find(title: String, author: String) async -> AudibleProduct? {
    struct Response: Decodable {
      let products: [Raw]
    }
    guard
      let data = try? await AudibleCatalog.get(
        "catalog/products",
        query: [
          URLQueryItem(name: "title", value: title),
          URLQueryItem(name: "author", value: author),
          URLQueryItem(name: "num_results", value: "5"),
          URLQueryItem(name: "products_sort_by", value: "Relevance"),
          URLQueryItem(name: "response_groups", value: responseGroups),
        ]
      ),
      let response = try? AudibleCatalog.decoder().decode(Response.self, from: data)
    else { return nil }
    // Lowercased letters and digits only, so punctuation and spacing don't matter.
    func key(_ text: String) -> String {
      String(text.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init))
    }
    let wanted = key(title)
    return response.products.lazy
      .filter { $0.authors?.contains { $0.name.contains("—") } != true }
      .compactMap(\.product)
      .first { key($0.title).hasPrefix(wanted) || wanted.hasPrefix(key($0.title)) }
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

    var product: AudibleProduct? {
      guard let title else { return nil }
      return AudibleProduct(
        asin: asin,
        title: title,
        // Translators and the like come as "Name — Translator".
        authors: authors?.map(\.name).filter { !$0.contains("—") } ?? [],
        narrators: narrators?.map(\.name) ?? [],
        coverURL: productImages?["500"].flatMap(URL.init(string:)),
        rating: rating?.rating,
        releaseDate: releaseDate
      )
    }
  }
}
