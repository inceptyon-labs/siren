import API
import Foundation
import Testing

@testable import SirenKit

struct SmartPlaylistMatchingTests {
  private let now = Date(timeIntervalSinceReferenceDate: 100 * 86_400)

  @Test(
    arguments: [
      (SmartPlaylist.Rule.genre(name: "fantasy"), ["dune"]),
      (.tag(name: "FAVORITE"), ["dune"]),
      (.author(name: "frank herbert"), ["dune", "messiah"]),
      // A whole name in the list, not part of one.
      (.author(name: "Herbert"), []),
      (.narrator(name: "Scott Brick"), ["messiah"]),
      // "Dune" isn't in "Children of Dune".
      (.series(name: "Dune"), ["dune", "messiah"]),
      (.progress(.notStarted), ["ebook", "new"]),
      (.progress(.inProgress), ["messiah"]),
      (.progress(.finished), ["dune"]),
      // An ebook has no length, so it isn't a short book.
      (.length(atLeast: nil, atMost: 3), ["new"]),
      (.length(atLeast: 20, atMost: nil), ["dune"]),
      (.length(atLeast: 5, atMost: 10), ["messiah"]),
      // 4.46 shows as 4.5 on Audible.
      (.rating(atLeast: 4.5), ["dune"]),
      (.addedWithin(days: 7), ["new"]),
      (.language(name: "english"), ["dune"]),
      (.explicit(true), ["messiah"]),
      (.explicit(false), ["dune", "ebook", "new"]),
    ] as [(SmartPlaylist.Rule, [String])]
  )
  func aRulePicksItsBooks(rule: SmartPlaylist.Rule, expected: [String]) throws {
    let playlist = SmartPlaylist(name: "p", rules: [rule], sort: .title)

    #expect(try playlist.books(from: library(), context: context).map(\.id).sorted() == expected)
  }

  @Test func aBookMustMatchEveryRule() throws {
    let both = SmartPlaylist(name: "p", rules: [.author(name: "Frank Herbert"), .progress(.finished)])
    let neither = SmartPlaylist(name: "p", rules: [.progress(.finished), .explicit(true)])

    #expect(try both.books(from: library(), context: context).map(\.id) == ["dune"])
    #expect(try neither.books(from: library(), context: context).isEmpty)
  }

  @Test(
    arguments: [
      (SmartPlaylist.Sort.recentlyAdded, ["new", "ebook", "messiah", "dune"]),
      (.rating, ["dune", "messiah", "ebook", "new"]),
      (.title, ["messiah", "dune", "ebook", "new"]),
      (.shortest, ["ebook", "new", "messiah", "dune"]),
      (.longest, ["dune", "messiah", "new", "ebook"]),
    ]
  )
  func sortsTheMatches(sort: SmartPlaylist.Sort, expected: [String]) throws {
    let playlist = SmartPlaylist(name: "p", sort: sort)

    #expect(try playlist.books(from: library(), context: context).map(\.id) == expected)
  }

  @Test func theLimitKeepsTheFirstOfTheSortedBooks() throws {
    let playlist = SmartPlaylist(name: "p", sort: .longest, limit: 2)

    #expect(try playlist.books(from: library(), context: context).map(\.id) == ["dune", "messiah"])
  }

  @Test func onlyRatingRulesAndSortsNeedRatings() {
    #expect(!SmartPlaylist(name: "p", rules: [.genre(name: "x")]).usesRatings)
    #expect(SmartPlaylist(name: "p", rules: [.rating(atLeast: 4)]).usesRatings)
    #expect(SmartPlaylist(name: "p", sort: .rating).usesRatings)
  }

  @Test func asksTheServerForTheMostSelectiveRule() throws {
    let filterData = try JSONDecoder().decode(
      FilterData.self,
      from: Data(
        #"{"genres": ["Sci-Fi?>"], "series": [{"id": "s1", "name": "Dune"}], "authors": [{"id": "a1", "name": "Frank"}]}"#
          .utf8
      )
    )
    func filter(_ rules: SmartPlaylist.Rule...) -> String? {
      SmartPlaylist(name: "p", rules: rules).serverFilter(filterData)
    }

    #expect(filter(.genre(name: "sci-fi?>"), .series(name: "dune")) == "series.czE")
    // The library's spelling, in base64 that survives a query string.
    #expect(filter(.genre(name: "sci-fi?>")) == "genres.U2NpLUZpPz4")
    #expect(filter(.author(name: "Nobody"), .progress(.finished)) == nil)
    #expect(SmartPlaylist(name: "p", rules: [.series(name: "Dune")]).serverFilter(nil) == nil)
  }

  private var context: SmartPlaylist.Context {
    .init(
      progress: ["dune": (1, true), "messiah": (0.5, false), "new": (0, false)],
      ratings: ["A1": 4.46, "A2": 4.44],
      now: now
    )
  }

  private func library() throws -> [Book] {
    let day = 86_400.0
    let added = { (daysAgo: Double) in 100 * day - daysAgo * day }
    let json = """
      [{"id": "dune", "libraryId": "l", "addedAt": \(added(40)), "updatedAt": 0, "media": {"duration": 75600,
         "tags": ["favorite"], "metadata": {"title": "Dune", "titleIgnorePrefix": "Dune", "asin": "A1",
         "authorName": "Frank Herbert", "narratorName": "Simon Vance", "seriesName": "Dune #1",
         "genres": ["Fantasy"], "language": "English"}}},
       {"id": "messiah", "libraryId": "l", "addedAt": \(added(30)), "updatedAt": 0, "media": {"duration": 28800,
         "metadata": {"title": "The Arrival", "titleIgnorePrefix": "Arrival, The", "asin": "A2", "explicit": true,
         "authorName": "Frank Herbert, Brian Herbert", "narratorName": "Scott Brick",
         "seriesName": "Saga #2, Dune #2"}}},
       {"id": "ebook", "libraryId": "l", "addedAt": \(added(20)), "updatedAt": 0, "media": {
         "metadata": {"title": "Emma", "titleIgnorePrefix": "Emma", "seriesName": "Children of Dune #3"}}},
       {"id": "new", "libraryId": "l", "addedAt": \(added(1)), "updatedAt": 0, "media": {"duration": 7200,
         "metadata": {"title": "Zed", "titleIgnorePrefix": "Zed"}}}]
      """
    return try JSONDecoder().decode([Book].self, from: Data(json.utf8))
  }
}
