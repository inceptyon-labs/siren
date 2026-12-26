import Foundation
import Testing

@testable import API
@testable import SirenKit

extension SharedClientTests {
  /// Likes live in a "Liked" playlist on the server.
  @MainActor
  struct LikesTests {
    @Test func theFirstLikeMakesThePlaylistAndLaterOnesUseIt() async throws {
      let server = try await PlaylistStub()
      defer { server.stop() }

      // Two at once must not make two playlists.
      async let first: Void = Likes.set(true, itemID: "a")
      async let second: Void = Likes.set(true, itemID: "b")
      _ = try await (first, second)
      try await Likes.set(true, itemID: "a")

      #expect(server.writes == ["POST /api/playlists", "POST /api/playlists/p/batch/add"])
      #expect(try await Likes.likedIDs() == ["a", "b"])
    }

    @Test func unlikingRemovesOnlyALikedBook() async throws {
      let server = try await PlaylistStub(liked: ["a"])
      defer { server.stop() }

      try await Likes.set(false, itemID: "never liked")
      #expect(server.writes.isEmpty)

      try await Likes.set(false, itemID: "a")
      #expect(server.writes == ["DELETE /api/playlists/p/item/a"])
      #expect(try await Likes.likedIDs().isEmpty)
    }

    @Test func aLikeIsDroppedWhenTheLibraryChangesBeforeItIsSaved() async throws {
      let server = try await PlaylistStub()
      defer { server.stop() }

      let save = Task { try await Likes.set(true, itemID: "a") }
      // Runs the like up to its own save task, which hasn't started.
      await Task.yield()
      try selectLibrary("another")

      await #expect(throws: CancellationError.self) { try await save.value }
      #expect(server.writes.isEmpty)
    }

    /// Keeps one "Liked" playlist, as the server would.
    @MainActor
    private struct PlaylistStub {
      private final class Liked: @unchecked Sendable {
        var items: [String]?
        init(_ items: [String]?) { self.items = items }
      }

      private let server: StubServer

      var writes: [String] { server.requests.filter { $0.method != "GET" }.map { "\($0.method) \($0.path)" } }

      init(liked: [String]? = nil) async throws {
        let state = Liked(liked)
        server = try StubServer { request in
          struct Item: Decodable { let libraryItemId: String }
          struct Body: Decodable { let items: [Item] }
          let sent = (try? JSONDecoder().decode(Body.self, from: request.body))?.items.map(\.libraryItemId) ?? []
          if request.method == "POST" { state.items = (state.items ?? []) + sent }
          if request.method == "DELETE" { state.items?.removeAll { request.path.hasSuffix("/\($0)") } }
          let items = (state.items ?? []).map {
            """
            {"libraryItemId": "\($0)", "libraryItem": {"id": "\($0)", "libraryId": "l", "addedAt": 0,
             "updatedAt": 0, "media": {"metadata": {"title": "\($0)"}}}}
            """
          }
          let playlist = """
            {"id": "p", "name": "Liked", "libraryId": "l", "userId": "u", "lastUpdate": 0, "createdAt": 0,
             "items": [\(items.joined(separator: ","))]}
            """
          guard request.method == "GET" else { return .init(body: playlist) }
          return .init(body: #"{"results": [\#(state.items == nil ? "" : playlist)], "total": 1, "page": 0}"#)
        }
        try signIn("likes", at: await server.start())
        try selectLibrary("l")
      }

      func stop() {
        server.stop()
        signOut("likes")
      }
    }
  }
}
