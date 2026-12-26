import API
import Foundation
import Testing

@testable import Models

/// Each test gets its own database, made active and deleted afterwards.
@MainActor
@Suite(.serialized)
final class MediaProgressSyncTests {
  private let serverID = "test-\(UUID().uuidString)"

  init() throws {
    try ModelContextProvider.shared.switchToServer(serverID)
  }

  deinit {
    let files = FileManager.default
    let folders = [
      files.containerURL(forSecurityApplicationGroupIdentifier: "group.com.inceptyon.siren"),
      files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
    ]
    for folder in folders.compactMap({ $0 }) {
      try? files.removeItem(at: folder.appending(path: serverID))
      try? files.removeItem(at: folder.appending(path: "\(serverID)-other"))
    }
  }

  @Test func keepsReadingProgressTheServerNeverGot() throws {
    try MediaProgress.updateEbookProgress(for: "book", ebookProgress: 0.4, ebookLocation: "page 40")

    let unsent = try MediaProgress.syncFromAPI(userData: user())

    #expect(unsent.map(\.bookID) == ["book"])
    #expect(try MediaProgress.fetch(bookID: "book")?.ebookProgress == 0.4)
    #expect(MediaProgress.progress(for: "book") == 0.4)
  }

  @Test func keepsAFinishedMarkTheServerNeverGot() throws {
    try MediaProgress.markAsFinished(for: "book")

    let unsent = try MediaProgress.syncFromAPI(userData: user())

    #expect(unsent.map(\.bookID) == ["book"])
    #expect(try MediaProgress.fetch(bookID: "book")?.isFinished == true)
  }

  @Test func returnsAnOfflineFinishedMarkOfABookTheServerHas() throws {
    let user = try user(progress: ["book": 300], lastUpdate: 2_000_000)
    try MediaProgress.syncFromAPI(userData: user)
    try MediaProgress.markAsFinished(for: "book")

    let unsent = try MediaProgress.syncFromAPI(userData: user)

    #expect(unsent.map(\.bookID) == ["book"])
    #expect(try MediaProgress.fetch(bookID: "book")?.isFinished == true)
  }

  @Test func returnsOfflineReadingProgressOfABookTheServerHas() throws {
    let user = try user(progress: ["book": 0], lastUpdate: 2_000_000)
    try MediaProgress.syncFromAPI(userData: user)
    try MediaProgress.updateEbookProgress(for: "book", ebookProgress: 0.4, ebookLocation: "page 40")

    let unsent = try MediaProgress.syncFromAPI(userData: user)

    #expect(unsent.map(\.bookID) == ["book"])
    #expect(try MediaProgress.fetch(bookID: "book")?.ebookProgress == 0.4)
  }

  /// A request can answer after a switch to another profile, which has rows for the same books.
  @Test func aRowSavedAfterASwitchStaysWithItsAccount() throws {
    try MediaProgress.updateProgress(for: "book", currentTime: 60, duration: 600, progress: 0.1)
    let row = try #require(try MediaProgress.fetch(bookID: "book"))
    try ModelContextProvider.shared.switchToServer("\(serverID)-other")
    try MediaProgress.updateProgress(for: "book", currentTime: 10, duration: 600, progress: 0.01)

    row.currentTime = 300
    try row.save()

    #expect(try MediaProgress.fetch(bookID: "book")?.currentTime == 10)
    try ModelContextProvider.shared.switchToServer(serverID)
    #expect(try MediaProgress.fetch(bookID: "book")?.currentTime == 300)
  }

  @Test func deletesProgressResetOnAnotherDevice() throws {
    try MediaProgress(bookID: "book", id: "server-id", currentTime: 60, duration: 600, progress: 0.1).save()

    let unsent = try MediaProgress.syncFromAPI(userData: user())

    #expect(unsent.isEmpty)
    #expect(try MediaProgress.fetch(bookID: "book") == nil)
    #expect(MediaProgress.progress(for: "book") == 0)
  }

  @Test func deletesAnEmptyRowTheServerDoesNotHave() throws {
    _ = try MediaProgress.getOrCreate(for: "opened", duration: 600)

    #expect(try MediaProgress.syncFromAPI(userData: user()).isEmpty)
    #expect(try MediaProgress.fetch(bookID: "opened") == nil)
  }

  @Test func leavesABookWithUnsentListeningToItsSession() throws {
    try MediaProgress.updateProgress(for: "book", currentTime: 60, duration: 600, progress: 0.1)
    try PlaybackSession(
      libraryItemID: "book",
      startTime: 0,
      currentTime: 60,
      pendingListeningTime: 60,
      duration: 600
    ).save()

    #expect(try MediaProgress.syncFromAPI(userData: user()).isEmpty)
    #expect(try MediaProgress.fetch(bookID: "book")?.currentTime == 60)
  }

  @Test func takesTheServersNewerPosition() throws {
    try MediaProgress.updateProgress(
      for: "book",
      currentTime: 60,
      duration: 600,
      progress: 0.1,
      lastUpdate: Date(timeIntervalSince1970: 1_000)
    )

    try MediaProgress.syncFromAPI(userData: user(progress: ["book": 300], lastUpdate: 2_000_000))

    let row = try #require(try MediaProgress.fetch(bookID: "book"))
    #expect(row.currentTime == 300)
    #expect(row.id == "progress-book")
  }

  @Test func keepsANewerLocalPosition() throws {
    try MediaProgress.updateProgress(
      for: "book",
      currentTime: 400,
      duration: 600,
      progress: 0.66,
      lastUpdate: Date(timeIntervalSince1970: 3_000)
    )

    let unsent = try MediaProgress.syncFromAPI(userData: user(progress: ["book": 300], lastUpdate: 2_000_000))

    #expect(unsent.isEmpty)  // its playback session sends it
    #expect(try MediaProgress.fetch(bookID: "book")?.currentTime == 400)
  }

  /// A full disk. The screens read the cache, so it still has to follow.
  @Test func aFailedSaveIsThrownAndTheScreenStillFollows() throws {
    try MediaProgress.updateProgress(for: "book", currentTime: 60, duration: 600, progress: 0.1)
    let row = try #require(try MediaProgress.fetch(bookID: "book"))

    try withFullDisk {
      #expect(throws: (any Error).self) {
        try MediaProgress.updateProgress(for: "book", currentTime: 300, duration: 600, progress: 0.5)
      }
      #expect(MediaProgress.progress(for: "book") == 0.5)

      #expect(throws: (any Error).self) { try row.delete() }
      #expect(MediaProgress.progress(for: "book") == 0)
    }
  }

  /// Runs `body` while this process can't write to files, as when the disk is full.
  private func withFullDisk(_ body: () throws -> Void) throws {
    var limit = rlimit()
    try #require(getrlimit(RLIMIT_FSIZE, &limit) == 0)
    let handler = signal(SIGXFSZ, SIG_IGN)
    var none = rlimit(rlim_cur: 0, rlim_max: limit.rlim_max)
    try #require(setrlimit(RLIMIT_FSIZE, &none) == 0)
    defer {
      setrlimit(RLIMIT_FSIZE, &limit)
      signal(SIGXFSZ, handler)
    }
    try body()
  }

  /// What the server sends for an account with these positions, out of 600 seconds.
  private func user(progress: [String: Double] = [:], lastUpdate: Int = 0) throws -> User {
    let rows = progress.map { bookID, time in
      """
      {"id": "progress-\(bookID)", "libraryItemId": "\(bookID)", "duration": 600, "progress": \(time / 600),
       "isFinished": false, "startedAt": 0, "currentTime": \(time), "lastUpdate": \(lastUpdate)}
      """
    }
    let json = """
      {"mediaProgress": [\(rows.joined(separator: ","))], "bookmarks": [],
       "permissions": {"update": true, "delete": false, "download": true}}
      """
    return try JSONDecoder().decode(User.self, from: Data(json.utf8))
  }
}
