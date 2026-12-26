import Foundation
import Testing

@testable import SirenKit

@MainActor
struct AudibleParsingTests {
  @Test func readsAProductAsAudibleSendsIt() throws {
    let raw = try raw(
      """
      {"asin": "A1", "title": "Dune", "release_date": "2007-01-02",
       "authors": [{"name": "Frank Herbert"}, {"name": "Ana Ruiz — Translator"}, {"name": "Jo Blanc - traducteur"}],
       "narrators": [{"name": "Scott Brick"}, {"name": "Simon Vance"}],
       "product_images": {"500": "https://example.invalid/dune.jpg"},
       "rating": {"overall_distribution": {"average_rating": 4.7, "num_ratings": 120},
                  "story_distribution": {"average_rating": 4.8, "num_ratings": 100},
                  "performance_distribution": {"average_rating": 0, "num_ratings": 0}}}
      """
    )
    let product = try #require(raw.product)

    #expect(raw.isTranslation)
    #expect(product.author == "Frank Herbert")
    #expect(product.narrator == "Scott Brick, Simon Vance")
    #expect(product.coverURL?.lastPathComponent == "dune.jpg")
    #expect(product.rating?.average == 4.7)
    #expect(product.rating?.count == 120)
    #expect(product.rating?.story == 4.8)
    #expect(product.rating?.performance == nil)
  }

  @Test func aProductWithoutATitleOrRatingsIsHandled() throws {
    #expect(try raw(#"{"asin": "A1"}"#).product == nil)
    let unrated = try raw(
      #"{"asin": "A1", "title": "Dune", "rating": {"overall_distribution": {"average_rating": 0, "num_ratings": 0}}}"#
    )
    #expect(unrated.product?.rating == nil)
    #expect(!unrated.isTranslation)
  }

  @Test(
    arguments: [
      // A subtitle and what's in brackets don't matter.
      ("Dune (Unabridged)", "Dune"),
      ("Dune: Book One", "Dune"),
      ("Les Misérables", "Les Miserables"),
      // Not a sequel, a dramatization or one part of a split book.
      ("Dune Messiah", nil),
      ("Dune (Dramatized Adaptation)", nil),
      ("Dune (1 of 3)", nil),
      ("Emma: The Graphic Novel", nil),
    ] as [(String, String?)]
  )
  func matchesATitleOnlyToTheSameBook(listed: String, wanted: String?) {
    let listings = [product("A1", listed)]
    let title = wanted ?? (listed.hasPrefix("Emma") ? "Emma: A Retelling" : "Dune")

    #expect((AudibleProducts.exactMatch(title: title, in: listings) != nil) == (wanted != nil))
  }

  @Test func prefersTheTitleAsWrittenThenTheMostRated() {
    let listings = [
      product("plain", "Dune", ratings: 900),
      product("cast", "Dune (Full-Cast Edition)", ratings: 5),
      product("popular", "Dune: Deluxe", ratings: 2000),
    ]

    #expect(AudibleProducts.exactMatch(title: "Dune (Full-Cast Edition)", in: listings)?.asin == "cast")
    #expect(AudibleProducts.exactMatch(title: "Dune", in: listings)?.asin == "plain")
  }

  @Test(
    arguments: [
      ("Dune: Book One (Unabridged)", "Frank Herbert", "Dune Frank Herbert"),
      ("Good Omens", "Neil Gaiman & Terry Pratchett", "Good Omens Neil Gaiman Terry Pratchett"),
      (
        "Patrick Stewart Performs Charles Dickens' A Christmas Carol", "Charles Dickens",
        "A Christmas Carol Charles Dickens"
      ),
    ]
  )
  func searchesWithoutTheExtras(title: String, author: String, expected: String) {
    #expect(AudibleProducts.searchText(title: title, author: author) == expected)
  }

  @Test(
    arguments: [
      ("2001-05-06", false, false, true),
      ("2099-01-01", true, false, true),
      // Audible's placeholder for "announced, no date".
      ("2200-01-01", true, true, false),
      (nil, false, false, false),
    ] as [(String?, Bool, Bool, Bool)]
  )
  func aSeriesBookKnowsWhetherItIsOut(date: String?, upcoming: Bool, unknown: Bool, hasDate: Bool) {
    let book = AudibleSeriesList.Book(product: product("A1", "Dune", date: date), sequence: "3.5")

    #expect(book.isUpcoming == upcoming)
    #expect(book.isDateUnknown == unknown)
    #expect((book.releaseDate != nil) == hasDate)
    #expect(book.position == 3.5)
  }

  @Test func seriesNamesCompareWithoutArticlesAndPunctuation() {
    #expect(AudibleSeries.normalized("The Wheel of Time") == AudibleSeries.normalized("Wheel of Time, A"))
  }

  private func raw(_ json: String) throws -> AudibleProducts.Raw {
    try AudibleCatalog.decoder().decode(AudibleProducts.Raw.self, from: Data(json.utf8))
  }

  private func product(_ asin: String, _ title: String, ratings: Int? = nil, date: String? = nil) -> AudibleProduct {
    AudibleProduct(
      asin: asin,
      title: title,
      authors: ["Frank Herbert"],
      narrators: [],
      coverURL: nil,
      rating: ratings.map { .init(average: 4, count: $0, story: nil, performance: nil) },
      releaseDate: date
    )
  }
}

/// Apple's chart feed.
struct PopularBooksFeedTests {
  @Test func readsAListOfBooks() throws {
    let entries = try entries(#"{"feed": {"entry": [\#(item("1", "Dune")), \#(item("2", "Emma"))]}}"#)

    #expect(entries.map(\.id.attributes.id) == ["1", "2"])
    #expect(entries.map(\.name.label) == ["Dune", "Emma"])
    #expect(entries.first?.artist?.label == "Someone")
  }

  /// Apple sends a lone object for one book, and leaves the key out for none.
  @Test func readsOneBookAndNoBooks() throws {
    #expect(try entries(#"{"feed": {"entry": \#(item("1", "Dune"))}}"#).map(\.name.label) == ["Dune"])
    #expect(try entries(#"{"feed": {}}"#).isEmpty)
  }

  private func item(_ id: String, _ name: String) -> String {
    """
    {"id": {"attributes": {"im:id": "\(id)"}}, "im:name": {"label": "\(name)"}, "im:artist": {"label": "Someone"}}
    """
  }

  private func entries(_ json: String) throws -> [PopularBooks.Feed.Item] {
    try JSONDecoder().decode(PopularBooks.Feed.self, from: Data(json.utf8)).feed.entries
  }
}
