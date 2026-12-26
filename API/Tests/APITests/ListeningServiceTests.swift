import Foundation
import Testing

@testable import API

extension SharedClientTests {
  @MainActor
  struct ProgressServiceTests {
    private var progress: ProgressService { Audiobookshelf.shared.progress }

    @Test func fetchesABooksProgress() async throws {
      let stub = try await ServiceStub(
        body: """
          {"id": "pr", "libraryItemId": "a", "progress": 0.5, "isFinished": false, "startedAt": 0,
           "currentTime": 30, "lastUpdate": 0}
          """
      )
      defer { stub.stop() }

      #expect(try await progress.fetch(bookID: "a")?.currentTime == 30)
      #expect(stub.calls == ["GET /api/me/progress/a"])
    }

    /// 404 is a book never opened; anything else is a failure.
    @Test(arguments: [404, 500])
    func onlyAMissingBookHasNoProgress(status: Int) async throws {
      let stub = try await ServiceStub(status: status)
      defer { stub.stop() }

      if status == 404 {
        #expect(try await progress.fetch(bookID: "a") == nil)
      } else {
        await #expect(throws: Audiobookshelf.AudiobookshelfError.self) { try await progress.fetch(bookID: "a") }
      }
    }

    @Test func sendsProgressWithTheShareListened() async throws {
      let stub = try await ServiceStub()
      defer { stub.stop() }

      try await progress.update(bookID: "a", currentTime: 30, duration: 120)
      var sent = try stub.sent()
      #expect(sent["progress"] as? Double == 0.25)
      #expect(sent["isFinished"] as? Bool == false)

      // Past the end counts as finished.
      try await progress.update(bookID: "a", currentTime: 130, duration: 120)
      sent = try stub.sent()
      #expect(sent["progress"] as? Double == 1)
      #expect(sent["isFinished"] as? Bool == true)

      // Reading leaves the listening position alone.
      try await progress.update(bookID: "a", ebookProgress: 0.4, ebookLocation: "page 40")
      sent = try stub.sent()
      #expect(Set(sent.keys) == ["ebookProgress", "ebookLocation"])

      try await progress.markAsFinished(bookID: "a")
      #expect(try stub.sent() as? [String: Bool] == ["isFinished": true])
      #expect(stub.calls == Array(repeating: "PATCH /api/me/progress/a", count: 4))
    }

    @Test func resetsAndHidesProgress() async throws {
      let stub = try await ServiceStub()
      defer { stub.stop() }

      try await progress.reset(progressID: "pr")
      try await progress.removeFromContinueListening("pr")

      #expect(
        stub.calls == ["DELETE /api/me/progress/pr", "GET /api/me/progress/pr/remove-from-continue-listening"]
      )
    }

    @Test func aRefusedUpdateKeepsTheStatusCode() async throws {
      let stub = try await ServiceStub(status: 404)
      defer { stub.stop() }

      let error = await #expect(throws: NetworkError.self) { try await progress.markAsFinished(bookID: "gone") }

      guard case .httpError(let status, _) = error else { return #expect(Bool(false), "not a status") }
      #expect(status == 404)
    }
  }

  @MainActor
  struct SessionRequestTests {
    private var sessions: SessionService { Audiobookshelf.shared.sessions }

    private var listened: SessionSync {
      SessionSync(
        id: "s",
        libraryItemId: "a",
        duration: 600,
        startTime: 0,
        currentTime: 60,
        timeListening: 60,
        startedAt: 1,
        updatedAt: 2,
        deviceInfo: .init(deviceID: "device", clientName: "Siren iOS", model: nil)
      )
    }

    @Test(arguments: [false, true])
    func startsASessionAskingForTheRightStream(transcode: Bool) async throws {
      let stub = try await ServiceStub(
        body: """
          {"id": "s", "userId": "u", "libraryItemId": "a", "currentTime": 42, "duration": 600,
           "audioTracks": [{"startOffset": 0, "duration": 600}], "libraryItem": \(ServiceStub.book("a"))}
          """
      )
      defer { stub.stop() }

      let session = try await sessions.start(
        itemID: "a",
        episodeID: transcode ? "e1" : nil,
        forceTranscode: transcode,
        sessionType: .watch,
        timeout: 10
      )

      #expect(session.currentTime == 42)
      #expect(session.audioTracks?.map(\.index) == [1])
      #expect(stub.calls == [transcode ? "POST /api/items/a/play/e1" : "POST /api/items/a/play"])
      let sent = try stub.sent()
      #expect(sent["forceTranscode"] as? Bool == transcode)
      #expect(sent["forceDirectPlay"] as? Bool == !transcode)
      let device = try #require(sent["deviceInfo"] as? [String: String])
      // The watch is its own device, so it doesn't take over the phone's session.
      #expect(device["deviceId"]?.hasSuffix("-watch") == true)
      #expect(device["clientName"] == "Siren Watch")
    }

    @Test func syncsAndClosesASession() async throws {
      let stub = try await ServiceStub()
      defer { stub.stop() }

      try await sessions.sync("s", timeListened: 12, currentTime: 340)
      #expect(try stub.sent() as? [String: Double] == ["timeListened": 12, "currentTime": 340])
      try await sessions.close("s")
      try await sessions.syncLocalSession(listened)
      #expect(try stub.sent()["timeListening"] as? Double == 60)
      try await sessions.syncLocalSessions([])
      try await sessions.syncLocalSessions([listened])
      #expect((try stub.sent()["sessions"] as? [[String: Any]])?.first?["id"] as? String == "s")
      #expect((try stub.sent()["deviceInfo"] as? [String: Any])?["deviceId"] as? String == "device")

      #expect(
        stub.calls == [
          "POST /api/session/s/sync", "POST /api/session/s/close", "POST /api/session/local",
          "POST /api/session/local-all",
        ]
      )
    }

    /// The offline sync tells a refused session from a lost connection by the status code.
    @Test func aRefusedLocalSessionKeepsTheStatusCode() async throws {
      let stub = try await ServiceStub(status: 400)
      defer { stub.stop() }

      let error = await #expect(throws: NetworkError.self) { try await sessions.syncLocalSession(listened) }

      guard case .httpError(let status, _) = error else { return #expect(Bool(false), "not a status") }
      #expect(status == 400)
    }

    @Test func listsABooksListeningSessions() async throws {
      let session = String(decoding: try JSONEncoder().encode(listened), as: UTF8.self)
      let stub = try await ServiceStub(
        body: #"{"numPages": 3, "page": 1, "itemsPerPage": 1, "sessions": [\#(session)]}"#
      )
      defer { stub.stop() }

      let response = try await sessions.getListeningSessions(itemID: "a", limit: 1, page: 1)

      #expect(response.numPages == 3 && response.page == 1)
      #expect(response.sessions.map(\.id) == ["s"])
      #expect(stub.calls == ["GET /api/me/item/listening-sessions/a"])
      #expect(stub.requests.first?.query == ["itemsPerPage": "1", "page": "1"])
    }
  }

  @MainActor
  struct LibrariesServiceTests {
    private var libraries: LibrariesService { Audiobookshelf.shared.libraries }
    nonisolated private static let two = """
      {"libraries": [{"id": "lib", "name": "Books"}, {"id": "pods", "name": "Pods", "mediaType": "podcast"}]}
      """

    @Test func fetchesAndRemembersTheLibraries() async throws {
      let stub = try await ServiceStub(body: Self.two)
      defer { stub.stop() }

      let fetched = try await libraries.fetch()

      #expect(fetched.map(\.mediaType) == [.book, .podcast])
      #expect(fetched.map(\.serverID) == ["services", "services"])
      #expect(libraries.libraries == fetched)
      #expect(stub.calls == ["GET /api/libraries"])
    }

    /// Checking another server must not replace the list on screen.
    @Test func anotherServersLibrariesAreNotRemembered() async throws {
      let stub = try await ServiceStub()
      defer { stub.stop() }
      let other = try StubServer { _ in .init(body: Self.two) }
      defer { other.stop() }
      addServer("elsewhere", at: try await other.start())
      defer { signOut("elsewhere") }

      let fetched = try await libraries.fetch(serverID: "elsewhere")

      #expect(fetched.map(\.serverID) == ["elsewhere", "elsewhere"])
      #expect(libraries.libraries.isEmpty)
      #expect(other.requests.first?.headers["authorization"] == "Bearer elsewhere")
      #expect(stub.requests.isEmpty)
      await #expect(throws: Audiobookshelf.AudiobookshelfError.self) { try await libraries.fetch(serverID: "gone") }
    }

    @Test func keepsHomesSectionsUntilCachesAreCleared() async throws {
      let stub = try await ServiceStub(body: "[]")
      defer { stub.stop() }
      #expect(libraries.getCachedPersonalized() == nil)

      _ = try await libraries.fetchPersonalized()

      #expect(stub.calls == ["GET /api/libraries/lib/personalized"])
      #expect(libraries.getCachedPersonalized()?.libraryID == "lib")
      libraries.clearAllCaches()
      #expect(libraries.getCachedPersonalized() == nil)
    }

    @Test func fetchesRecentEpisodes() async throws {
      let stub = try await ServiceStub(body: #"{"episodes": []}"#)
      defer { stub.stop() }

      _ = try await libraries.fetchRecentEpisodes(limit: 20, page: 1)

      #expect(stub.calls == ["GET /api/libraries/lib/recent-episodes"])
      #expect(stub.requests.first?.query == ["limit": "20", "page": "1"])
    }

    @Test func aFailedFetchKeepsTheOldList() async throws {
      let stub = try await ServiceStub { _ in .init(status: 500) }
      defer { stub.stop() }
      let old = try JSONDecoder().decode([Library].self, from: Data(#"[{"id": "old", "name": "Old"}]"#.utf8))
      libraries.libraries = old

      await #expect(throws: Audiobookshelf.AudiobookshelfError.self) { try await libraries.fetch() }

      #expect(libraries.libraries == old)
    }
  }
}
