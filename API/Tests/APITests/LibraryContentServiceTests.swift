import Combine
import Foundation
import Testing

@testable import API

extension SharedClientTests {
  @MainActor
  struct BooksServiceTests {
    private var books: BooksService { Audiobookshelf.shared.books }

    @Test func fetchesAPageOfTheSelectedLibrary() async throws {
      let stub = try await ServiceStub(body: #"{"results": [\#(ServiceStub.book("a"))], "total": 9, "page": 2}"#)
      defer { stub.stop() }

      let page = try await books.fetch(
        limit: 1,
        page: 2,
        sortBy: .addedAt,
        ascending: false,
        collapseSeries: true,
        filter: "genres.eA"
      )

      #expect(page.results.map(\.title) == ["a"])
      #expect(page.total == 9 && page.page == 2)
      #expect(page.results.first?.addedAt == Date(timeIntervalSince1970: 5))
      #expect(stub.calls == ["GET /api/libraries/lib/items"])
      #expect(
        stub.requests.first?.query == [
          "minified": "1", "limit": "1", "page": "2", "sort": "addedAt", "desc": "1", "collapseseries": "1",
          "filter": "genres.eA",
        ]
      )
    }

    @Test func fetchesOneBookExpandedAndAnotherLibrary() async throws {
      let stub = try await ServiceStub { request in
        request.path == "/api/items/a"
          ? .init(body: ServiceStub.book("a"))
          : .init(body: #"{"results": [], "total": 0, "page": 0}"#)
      }
      defer { stub.stop() }

      #expect(try await books.fetch(id: "a").title == "a")
      #expect(try await books.fetch(libraryID: "other").results.isEmpty)

      #expect(stub.calls == ["GET /api/items/a", "GET /api/libraries/other/items"])
      #expect(stub.requests.first?.query == ["expanded": "1"])
      #expect(stub.requests.last?.query == ["minified": "1"])
    }
  }

  @MainActor
  struct PlaylistsServiceTests {
    private var playlists: PlaylistsService { Audiobookshelf.shared.playlists }

    @Test func readsPlaylists() async throws {
      let stub = try await ServiceStub { request in
        request.path == "/api/playlists/p"
          ? .init(body: ServiceStub.playlist)
          : .init(body: #"{"results": [\#(ServiceStub.playlist)], "total": 1, "page": 0}"#)
      }
      defer { stub.stop() }

      let page = try await playlists.fetch(limit: 5, page: 0)
      let one = try await playlists.fetch(id: "p")

      #expect(page.results.map(\.name) == ["Road trip"])
      #expect(one.books.map(\.id) == ["a"])
      #expect(one.lastUpdate == Date(timeIntervalSince1970: 2))
      #expect(stub.calls == ["GET /api/libraries/lib/playlists", "GET /api/playlists/p"])
      #expect(stub.requests.first?.query == ["limit": "5", "page": "0"])
    }

    /// Screens showing playlists reload on `didChange`.
    @Test func changesAnnounceThemselves() async throws {
      let stub = try await ServiceStub(body: ServiceStub.playlist)
      defer { stub.stop() }
      var changes = 0
      let watching = playlists.didChange.sink { changes += 1 }
      defer { watching.cancel() }

      _ = try await playlists.create(name: "Road trip", items: ["a"])
      let created = try stub.sent()
      #expect(created["libraryId"] as? String == "lib")
      #expect(created["name"] as? String == "Road trip")
      #expect(created["items"] as? [[String: String]] == [["libraryItemId": "a"]])

      _ = try await playlists.addItems(playlistID: "p", items: ["show"], episodeID: "e1")
      #expect(try stub.sent()["items"] as? [[String: String]] == [["libraryItemId": "show", "episodeId": "e1"]])

      _ = try await playlists.removeItems(playlistID: "p", items: [("a", nil), ("show", "e1")])
      #expect((try stub.sent()["items"] as? [[String: String]])?.count == 2)

      _ = try await playlists.update(playlistID: "p", name: "Renamed")
      #expect(try stub.sent() as? [String: String] == ["name": "Renamed"])

      _ = try await playlists.removeItem(playlistID: "p", libraryItemID: "show", episodeID: "e1")
      try await playlists.delete(playlistID: "p")

      #expect(
        stub.calls == [
          "POST /api/playlists", "POST /api/playlists/p/batch/add", "POST /api/playlists/p/batch/remove",
          "PATCH /api/playlists/p", "DELETE /api/playlists/p/item/show/e1", "DELETE /api/playlists/p",
        ]
      )
      #expect(changes == 6)
    }

    @Test func aRefusedChangeIsNotAnnounced() async throws {
      let stub = try await ServiceStub(status: 403)
      defer { stub.stop() }
      var changes = 0
      let watching = playlists.didChange.sink { changes += 1 }
      defer { watching.cancel() }

      await #expect(throws: NetworkError.self) { try await playlists.delete(playlistID: "p") }

      #expect(changes == 0)
    }
  }

  @MainActor
  struct CollectionsServiceTests {
    private var collections: CollectionsService { Audiobookshelf.shared.collections }

    @Test func readsCollections() async throws {
      let stub = try await ServiceStub { request in
        request.path == "/api/collections/c"
          ? .init(body: ServiceStub.collection)
          : .init(body: #"{"results": [\#(ServiceStub.collection)], "total": 1, "page": 0}"#)
      }
      defer { stub.stop() }

      let page = try await collections.fetch(limit: 5, page: 0)
      let one = try await collections.fetch(id: "c")

      #expect(page.results.map(\.name) == ["Classics"])
      #expect(one.itemCount == 1)
      #expect(stub.calls == ["GET /api/libraries/lib/collections", "GET /api/collections/c"])
      #expect(stub.requests.first?.query == ["limit": "5", "page": "0"])
    }

    @Test func changesAnnounceThemselves() async throws {
      let stub = try await ServiceStub(body: ServiceStub.collection)
      defer { stub.stop() }
      var changes = 0
      let watching = collections.didChange.sink { changes += 1 }
      defer { watching.cancel() }

      _ = try await collections.create(name: "Classics", items: ["a"])
      let created = try stub.sent()
      #expect(created["libraryId"] as? String == "lib")
      #expect(created["books"] as? [String] == ["a"])

      _ = try await collections.addItems(collectionID: "c", items: ["b"])
      #expect(try stub.sent()["books"] as? [String] == ["b"])
      _ = try await collections.removeItems(collectionID: "c", items: ["b"])
      _ = try await collections.update(collectionID: "c", description: "Old ones")
      #expect(try stub.sent() as? [String: String] == ["description": "Old ones"])
      try await collections.delete(collectionID: "c")

      #expect(
        stub.calls == [
          "POST /api/collections", "POST /api/collections/c/batch/add", "POST /api/collections/c/batch/remove",
          "PATCH /api/collections/c", "DELETE /api/collections/c",
        ]
      )
      #expect(changes == 5)
    }
  }

  @MainActor
  struct BookmarksServiceTests {
    @Test func createsRenamesAndDeletesABookmark() async throws {
      let stub = try await ServiceStub(body: #"{"libraryItemId": "a", "time": 12, "title": "Here", "createdAt": 1}"#)
      defer { stub.stop() }
      let bookmarks = Audiobookshelf.shared.bookmarks

      let created = try await bookmarks.create(bookID: "a", title: "Here", time: 12)
      #expect(created.bookID == "a" && created.time == 12)
      #expect(try stub.sent()["title"] as? String == "Here")
      #expect(try stub.sent()["time"] as? Int == 12)

      _ = try await bookmarks.update(bookmark: .init(bookID: "a", time: 12, title: "There", createdAt: 1))
      #expect(try stub.sent()["title"] as? String == "There")

      try await bookmarks.delete(bookID: "a", time: 12)

      #expect(
        stub.calls == [
          "POST /api/me/item/a/bookmark", "PATCH /api/me/item/a/bookmark", "DELETE /api/me/item/a/bookmark/12",
        ]
      )
    }
  }

  @MainActor
  struct PodcastsServiceTests {
    private var podcasts: PodcastsService { Audiobookshelf.shared.podcasts }
    nonisolated private static let podcast = """
      {"id": "show", "libraryId": "lib", "addedAt": 0, "updatedAt": 0,
       "media": {"metadata": {"title": "Daily"}, "numEpisodes": 4}}
      """

    @Test func fetchesPodcasts() async throws {
      let stub = try await ServiceStub { request in
        request.path == "/api/items/show"
          ? .init(body: Self.podcast)
          : .init(body: #"{"results": [\#(Self.podcast)], "total": 1, "page": 0}"#)
      }
      defer { stub.stop() }

      let page = try await podcasts.fetch(limit: 2, page: 0, sortBy: .title, ascending: false, filter: "f")
      let one = try await podcasts.fetch(id: "show")

      #expect(page.results.map(\.title) == ["Daily"])
      #expect(one.numEpisodes == 4)
      #expect(stub.calls == ["GET /api/libraries/lib/items", "GET /api/items/show"])
      #expect(
        stub.requests.first?.query == [
          "minified": "1", "include": "rssfeed,numEpisodesIncomplete,share", "limit": "2", "page": "0",
          "sort": "media.metadata.title", "desc": "1", "filter": "f",
        ]
      )
      #expect(stub.requests.last?.query == ["expanded": "1"])
    }

    /// Audiobookshelf downloads an episode from its `cleanUrl`.
    @Test func readsAFeedAndAsksForItsEpisodes() async throws {
      let stub = try await ServiceStub { request in
        request.path == "/api/podcasts/feed"
          ? .init(
            body: """
              {"podcast": {"metadata": {"title": "Daily"}, "episodes": [
                {"guid": "g", "title": "One", "enclosure": {"url": "https://example.invalid/1.mp3"}}]}}
              """
          )
          : .init()
      }
      defer { stub.stop() }

      let feed = try await podcasts.fetchFeed(rssURL: "https://example.invalid/rss")
      #expect(try stub.sent() as? [String: String] == ["rssFeed": "https://example.invalid/rss"])
      try await podcasts.downloadEpisodes(podcastID: "show", episodes: feed.episodes)

      #expect(stub.calls == ["POST /api/podcasts/feed", "POST /api/podcasts/show/download-episodes"])
      let sent = try #require(try JSONSerialization.jsonObject(with: stub.requests[1].body) as? [[String: Any]])
      #expect(sent.first?["guid"] as? String == "g")
      #expect(sent.first?["cleanUrl"] as? String == "https://example.invalid/1.mp3")
    }
  }
}
