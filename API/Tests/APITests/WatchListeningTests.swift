import Foundation
import Testing

@testable import API

struct WatchListeningTests {
  private let now = Date(timeIntervalSince1970: 1_000_000)

  @Test func savesOnlyTheActiveSignInsListening() {
    #expect(WatchListening.belongs("anna", to: "anna"))
    #expect(!WatchListening.belongs("anna", to: "ben"))
    #expect(!WatchListening.belongs("anna", to: nil))
  }

  @Test func savesUnmarkedListeningForTheActiveSignIn() {
    #expect(WatchListening.belongs(nil, to: "ben"))
    #expect(!WatchListening.belongs(nil, to: nil))
  }

  @Test func addsAListenToTheSessionOfTheSameBookAndSignIn() {
    var sessions: [WatchLocalSession] = []
    listen(&sessions, serverID: "anna", currentTime: 130, now: now)
    listen(&sessions, serverID: "anna", currentTime: 160, now: now + 30)

    #expect(sessions.count == 1)
    #expect(sessions.first?.startTime == 100)
    #expect(sessions.first?.currentTime == 160)
    #expect(sessions.first?.timeListening == 60)
    #expect(sessions.first?.startedAt == now - 30)
    #expect(sessions.first?.updatedAt == now + 30)
  }

  @Test func keepsEachSignInsListeningApart() {
    var sessions: [WatchLocalSession] = []
    listen(&sessions, serverID: nil, currentTime: 30, now: now)
    listen(&sessions, serverID: "anna", currentTime: 500, now: now)
    listen(&sessions, serverID: "ben", currentTime: 90, now: now)

    #expect(sessions.map(\.serverID) == [nil, "anna", "ben"])
    #expect(sessions.map(\.currentTime) == [30, 500, 90])
    #expect(sessions.map(\.timeListening) == [30, 30, 30])
  }

  @Test func readsSessionsStoredBeforeTheyWereMarked() throws {
    let stored = """
      [{"id": "one", "bookID": "book", "duration": 3600, "startTime": 0, "currentTime": 30,
        "timeListening": 30, "startedAt": 0, "updatedAt": 30}]
      """

    let sessions = try JSONDecoder().decode([WatchLocalSession].self, from: Data(stored.utf8))

    #expect(sessions.map(\.id) == ["one"])
    #expect(sessions.first?.serverID == nil)
    #expect(sessions.first?.timeListening == 30)
  }

  @Test func dropsOnlyConfirmedSessionsThatAreIdle() throws {
    var sessions: [WatchLocalSession] = []
    for bookID in ["confirmed", "unconfirmed", "continued", "recent"] {
      listen(&sessions, bookID: bookID, serverID: "anna", currentTime: 30, now: now)
    }
    let ids = Dictionary(uniqueKeysWithValues: sessions.map { ($0.bookID, $0.id) })
    let updatedAt = now.timeIntervalSince1970
    let synced = [
      try #require(ids["confirmed"]): updatedAt,
      try #require(ids["continued"]): updatedAt - 30,
      try #require(ids["recent"]): updatedAt + 3600,
    ]
    sessions[3].updatedAt = now + 3600

    let kept = sessions.remaining(synced: synced, idleFor: 3600, now: now + 3601)

    #expect(kept.map(\.bookID) == ["unconfirmed", "continued", "recent"])
  }

  @Test func givesEachSignInItsOwnPositions() {
    var others: [String: WatchPositions] = [:]
    let annas = WatchPositions(times: ["book": 500], updatedAt: ["book": 2])
    let bens = WatchPositions(times: ["book": 90], updatedAt: ["book": 1])

    #expect(others.exchange(annas, of: "anna", for: "ben") == WatchPositions())
    #expect(others.exchange(bens, of: "ben", for: "anna") == annas)
    #expect(others == ["ben": bens])
  }

  @Test func countsADownloadForTheActiveSignInOnTheSameServer() {
    let addresses = ["anna": ["home:80", "books.example:443"], "ben": ["books.example:443"]]

    #expect(WatchListening.listener(active: "ben", downloadedBy: "anna", addresses: addresses) == "ben")
    #expect(WatchListening.listener(active: "ben", downloadedBy: nil, addresses: addresses) == "ben")
  }

  @Test func countsADownloadFromAnotherServerForWhoeverDownloadedIt() {
    let addresses = ["anna": ["home:80"], "ben": ["books.example:443"]]

    #expect(WatchListening.listener(active: "ben", downloadedBy: "anna", addresses: addresses) == "anna")
  }

  private func listen(
    _ sessions: inout [WatchLocalSession],
    bookID: String = "book",
    serverID: String?,
    currentTime: Double,
    now: Date
  ) {
    sessions.record(
      bookID: bookID,
      podcastID: nil,
      serverID: serverID,
      currentTime: currentTime,
      timeListened: 30,
      duration: 3600,
      now: now
    )
  }
}
