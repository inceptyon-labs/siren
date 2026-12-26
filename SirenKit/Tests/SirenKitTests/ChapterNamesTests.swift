import Foundation
import Testing

@testable import API
@testable import SirenKit

@MainActor
struct ChapterNamesTests {
  @Test(arguments: ["Chapter 1", "01", "Track 3", "Disc 2 of 4", "Dune - 07", "Kapitel 12", "Dune"])
  func aNumberIsNotAName(title: String) {
    #expect(ChapterNames.isNumbered(title, bookTitle: "Dune"))
  }

  @Test(arguments: ["Prologue", "Chapter 1: The Gom Jabbar", "1984 Revisited"])
  func aNameIsKept(title: String) {
    #expect(!ChapterNames.isNumbered(title, bookTitle: "Dune"))
  }

  @Test func putsAudiblesNamesOnTheBooksOwnMarks() throws {
    let outcome = try match(audible(["Prologue", "The Storm"]), marks: [(0, 99), (99, 200)], duration: 200)

    guard case .ready(let chapters) = outcome else { return #expect(Bool(false), "\(outcome)") }
    #expect(chapters.map(\.title) == ["Prologue", "The Storm"])
    #expect(chapters.map(\.start) == [0, 99])
    #expect(chapters.map(\.end) == [99, 200])
  }

  /// The file was cut without Audible's intro and outro.
  @Test func movesAudiblesStartsWhenTheIntroWasCutOff() throws {
    let answer = try audible(["Prologue", "The Storm"], starts: [0, 130], length: 330, intro: 30, outro: 100)

    let outcome = ChapterNames.match(answer, marks: [(0, 100), (100, 200)], duration: 200, bookTitle: "Dune")

    guard case .ready(let chapters) = outcome else { return #expect(Bool(false), "\(outcome)") }
    #expect(chapters.map(\.title) == ["Prologue", "The Storm"])
    #expect(chapters.map(\.start) == [0, 100])
  }

  @Test func refusesNamesThatWouldNotLineUp() throws {
    let answer = try audible(["Prologue", "The Storm"])

    guard case .marksDiffer = match(answer, marks: [(0, 50), (50, 200)], duration: 200) else {
      return #expect(Bool(false), "marks differ")
    }
    guard case .marksDiffer = match(answer, marks: [(0, 99), (99, 150), (150, 200)], duration: 200) else {
      return #expect(Bool(false), "counts differ")
    }
    guard case .lengthDiffers(let seconds) = match(answer, marks: [(0, 99), (99, 500)], duration: 500) else {
      return #expect(Bool(false), "lengths differ")
    }
    #expect(seconds == -300)
  }

  @Test func saysWhenAudibleHasNothingBetter() throws {
    guard
      case .noNames = match(try audible(["Chapter 1", "Opening Credits"]), marks: [(0, 99), (99, 200)], duration: 200)
    else { return #expect(Bool(false), "only numbers and credits") }
    guard case .notFound = match(try audible(["Prologue"], starts: [0]), marks: [(0, 200)], duration: 200)
    else { return #expect(Bool(false), "one chapter") }
  }

  private func match(
    _ answer: ChapterNames.Audnexus,
    marks: [(start: Double, end: Double)],
    duration: Double
  ) -> ChapterNames.Outcome {
    ChapterNames.match(answer, marks: marks, duration: duration, bookTitle: "Dune")
  }

  private func audible(
    _ titles: [String],
    starts: [Double] = [0, 100],
    length: Double = 200,
    intro: Double = 0,
    outro: Double = 0
  ) throws -> ChapterNames.Audnexus {
    let items = zip(titles, starts).enumerated().map { index, pair in
      let end = index + 1 < starts.count ? starts[index + 1] : length
      return #"{"title": "\#(pair.0)", "startOffsetMs": \#(pair.1 * 1000), "lengthMs": \#((end - pair.1) * 1000)}"#
    }
    let json = """
      {"chapters": [\(items.joined(separator: ","))], "runtimeLengthMs": \(length * 1000),
       "brandIntroDurationMs": \(intro * 1000), "brandOutroDurationMs": \(outro * 1000)}
      """
    return try JSONDecoder().decode(ChapterNames.Audnexus.self, from: Data(json.utf8))
  }
}

extension SharedClientTests {
  @MainActor
  struct ChapterNameScanTests {
    /// Only books with an ASIN whose chapters are all numbered are looked up.
    @Test func scansTheLibraryAndSavesTheNames() async throws {
      let stub = try StubServer { request in
        func book(_ id: String, asin: String?, titles: [String]) -> String {
          let chapters = titles.enumerated().map {
            #"{"id": \#($0), "start": \#($0 * 100), "end": \#($0 * 100 + 100), "title": "\#($1)"}"#
          }
          let asin = asin.map { #""asin": "\#($0)", "# } ?? ""
          return """
            {"id": "\(id)", "libraryId": "l", "addedAt": 0, "updatedAt": 0, "media": {"duration": 200,
             "metadata": {\(asin)"title": "\(id)"}, "chapters": [\(chapters.joined(separator: ","))]}}
            """
        }
        let numbered = book("numbered", asin: "A1", titles: ["Chapter 1", "Chapter 2"])
        let named = book("named", asin: "A2", titles: ["Prologue", "Chapter 2"])
        let unknown = book("unknown", asin: nil, titles: ["Chapter 1", "Chapter 2"])
        switch request.path {
        case "/api/libraries/l/items": return .init(body: #"{"results": [\#(numbered), \#(named), \#(unknown)]}"#)
        case "/api/items/numbered": return .init(body: numbered)
        case "/api/items/named": return .init(body: named)
        case "/api/search/chapters":
          return .init(
            body: """
              {"runtimeLengthMs": 200000, "chapters": [
                {"title": "Prologue", "startOffsetMs": 0, "lengthMs": 100000},
                {"title": "The Storm", "startOffsetMs": 100000, "lengthMs": 100000}]}
              """
          )
        default: return .init()
        }
      }
      defer { stub.stop() }
      try signIn("chapters", at: await stub.start())
      defer { signOut("chapters") }

      var checked: [Int] = []
      let results = try await ChapterNames.scan(libraryID: "l") { checked.append($0.checked) }

      #expect(results.map(\.id) == ["numbered"])
      #expect(checked == [0, 1, 2])
      #expect(!stub.requests.contains { $0.path == "/api/items/unknown" })
      #expect(stub.requests.first { $0.path == "/api/search/chapters" }?.query["asin"] == "A1")
      guard case .ready(let chapters) = results.first?.outcome else { return #expect(Bool(false), "not ready") }

      try await ChapterNames.save(chapters, bookID: "numbered")

      let saved = try #require(stub.requests.last)
      #expect(saved.method == "POST" && saved.path == "/api/items/numbered/chapters")
      let json = try #require(try JSONSerialization.jsonObject(with: saved.body) as? [String: [[String: Any]]])
      #expect(json["chapters"]?.compactMap { $0["title"] as? String } == ["Prologue", "The Storm"])
    }
  }
}
