import API
import Foundation
import Models
import Testing

@testable import SirenKit

@MainActor
@Suite(.serialized)
final class OfflineProgressTests {
  private let serverID = "test-\(UUID().uuidString)"

  init() throws {
    try ModelContextProvider.shared.switchToServer(serverID)
  }

  @Test func sendsOnlyTheReadingPositionOfABookNeverPlayed() async {
    let row = MediaProgress(bookID: "ebook", ebookProgress: 0.4, ebookLocation: "page 40")

    let sent = await send([row])

    #expect(sent.map(\.path) == ["ebook"])
    #expect(sent.first?.ebookProgress == 0.4)
    #expect(sent.first?.ebookLocation == "page 40")
    #expect(sent.first?.duration == nil)
    #expect(sent.first?.currentTime == nil)
    #expect(sent.first?.isFinished == nil)
  }

  @Test func sendsAFinishedMarkWithoutAPosition() async {
    let sent = await send([MediaProgress(bookID: "book", duration: 0, progress: 1, isFinished: true)])

    #expect(sent.first?.isFinished == true)
    #expect(sent.first?.currentTime == nil)
    #expect(sent.first?.duration == nil)
  }

  /// Another device can have listened further than this one in the meantime.
  @Test func leavesOutThePositionOfABookTheServerHas() async {
    let row = MediaProgress(bookID: "book", id: "server-id", currentTime: 60, duration: 600, ebookProgress: 0.4)

    let sent = await send([row])

    #expect(sent.first?.ebookProgress == 0.4)
    #expect(sent.first?.currentTime == nil)
    #expect(sent.first?.duration == nil)
  }

  @Test func goesOnAfterAFailureAndTriesThatBookAgainNextTime() async {
    let rows = ["first", "second"].map { MediaProgress(bookID: $0, ebookProgress: 0.5) }
    var tried: [String] = []

    for _ in 1...2 {
      await OfflineProgress.send(rows) {
        tried.append($0.path)
        if $0.path == "first" { throw URLError(.notConnectedToInternet) }
      }.value
    }

    #expect(tried == ["first", "second", "first", "second"])
  }

  @Test func stopsAskingAboutABookTheServerDoesNotHave() async {
    let row = MediaProgress(bookID: "gone", ebookProgress: 0.5)
    var tries = 0

    for _ in 1...2 {
      await OfflineProgress.send([row]) { _ in
        tries += 1
        throw NetworkError.httpError(statusCode: 404, message: nil)
      }.value
    }

    #expect(tries == 1)
  }

  @Test func sendsNothingToTheNextProfile() async {
    let rows = ["first", "second"].map { MediaProgress(bookID: $0, ebookProgress: 0.5) }
    var tried: [String] = []

    await OfflineProgress.send(rows) {
      tried.append($0.path)
      try ModelContextProvider.shared.switchToServer("\(self.serverID)-other")
    }.value

    #expect(tried == ["first"])
  }

  private func send(_ rows: [MediaProgress]) async -> [OfflineProgress.Update] {
    var sent: [OfflineProgress.Update] = []
    await OfflineProgress.send(rows) { sent.append($0) }.value
    return sent
  }
}
