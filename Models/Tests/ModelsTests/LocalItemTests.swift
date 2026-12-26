import API
import Foundation
import Testing

@testable import Models

/// Part of the progress suite, so it never switches databases while one of those tests runs.
extension MediaProgressSyncTests {
  @Test func savingABookAgainUpdatesItAndKeepsItsDownload() throws {
    let downloaded = Date(timeIntervalSince1970: 1_000)
    try LocalBook(
      bookID: "book",
      title: "Old title",
      coverURL: URL(string: "https://example.invalid/cover?v=1"),
      duration: 100,
      tracks: [Track(index: 1, startOffset: 0, duration: 100, relativePath: URL(string: "books/1.m4b"))],
      downloadedAt: downloaded,
      ebookFile: URL(string: "books/1.epub")
    ).save()

    // What a fresh answer from the server looks like: no local files.
    try LocalBook(
      bookID: "book",
      title: "New title",
      duration: 120,
      tracks: [Track(index: 1, startOffset: 0, duration: 120)]
    ).save()

    #expect(try LocalBook.fetchAll().count == 1)
    let book = try #require(try LocalBook.fetch(bookID: "book"))
    #expect(book.title == "New title")
    #expect(book.duration == 120)
    #expect(book.isDownloaded)
    #expect(book.orderedTracks.first?.relativePath == URL(string: "books/1.m4b"))
    #expect(book.downloadedAt == downloaded)
    #expect(book.mediaType == [.audiobook, .ebook])
  }

  @Test func aBookThatWasNotDownloadedTakesTheNewTracks() throws {
    try LocalBook(bookID: "book", title: "Book", duration: 100).save()
    let tracks = [2, 1].map { Track(index: $0, startOffset: Double($0 - 1) * 60, duration: 60) }

    try LocalBook(bookID: "book", title: "Book", duration: 120, tracks: tracks).save()

    let book = try #require(try LocalBook.fetch(bookID: "book"))
    #expect(book.orderedTracks.map(\.index) == [1, 2])
    #expect(!book.isDownloaded)
  }

  /// Narration made on this device replaces the server's chapters and length, until audio arrives.
  @Test func keepsImportedNarrationWhenTheServerHasNoAudio() throws {
    let narration = Track(index: 1, startOffset: 0, duration: 300, relativePath: URL(string: "narration/1.m4a"))
    try LocalBook(
      bookID: "book",
      title: "Book",
      duration: 300,
      tracks: [narration],
      chapters: [Chapter(id: 0, start: 0, end: 300, title: "Narrated")]
    ).save()

    try LocalBook(bookID: "book", title: "Renamed", duration: 0).save()

    let book = try #require(try LocalBook.fetch(bookID: "book"))
    #expect(book.title == "Renamed")
    #expect(book.duration == 300)
    #expect(book.orderedChapters.map(\.title) == ["Narrated"])
    #expect(book.hasImportedNarration)

    try LocalBook(
      bookID: "book",
      title: "Renamed",
      duration: 500,
      tracks: [Track(index: 1, startOffset: 0, duration: 500)]
    ).save()

    let replaced = try #require(try LocalBook.fetch(bookID: "book"))
    #expect(!replaced.hasImportedNarration)
    #expect(replaced.duration == 500)
  }

  @Test func downloadedBooksKeepTheOrderTheListenerChose() throws {
    for (index, id) in ["a", "b", "c"].enumerated() {
      try LocalBook(bookID: id, title: id, duration: 1, displayOrder: index).save()
    }

    try LocalBook.updateDisplayOrders(["c", "a", "b"])

    #expect(try LocalBook.fetchAll().sorted().map(\.bookID) == ["c", "a", "b"])
    try #require(try LocalBook.fetch(bookID: "a")).delete()
    #expect(try LocalBook.fetchAll().sorted().map(\.bookID) == ["c", "b"])
  }

  @Test func aBookFromTheServerKeepsItsDetails() throws {
    let json = """
      {"id": "book", "libraryId": "lib", "addedAt": 0, "updatedAt": 0, "media": {"duration": 60,
       "chapters": [{"id": 0, "start": 0, "end": 60, "title": "One"}],
       "tracks": [{"index": 1, "startOffset": 0, "duration": 60, "metadata": {"filename": "1.mp3"}}],
       "metadata": {"title": "Dune", "authors": [{"id": "a", "name": "Frank"}, {"id": "b", "name": "Brian"}],
       "narrators": ["Scott"], "series": {"id": "s", "name": "Dune", "sequence": "1"}, "explicit": true}}}
      """
    try LocalBook(from: JSONDecoder().decode(Book.self, from: Data(json.utf8))).save()

    let book = try #require(try LocalBook.fetch(bookID: "book"))
    #expect(book.libraryID == "lib")
    #expect(Set(book.authors.map(\.name)) == ["Frank", "Brian"])
    #expect(book.narrators == ["Scott"])
    #expect(book.series.map(\.sequence) == ["1"])
    #expect(book.orderedChapters.map(\.title) == ["One"])
    #expect(book.orderedTracks.map(\.filename) == ["1.mp3"])
    #expect(book.isExplicit)
    #expect(!book.isDownloaded)
  }

  @Test func savingAnEpisodeAgainKeepsItsDownload() throws {
    let podcast = LocalPodcast(podcastID: "show", title: "Daily", author: "Host")
    try podcast.save()
    let downloaded = Date(timeIntervalSince1970: 1_000)
    try LocalEpisode(
      episodeID: "e",
      podcast: podcast,
      title: "Old",
      duration: 60,
      track: Track(index: 1, startOffset: 0, duration: 60, relativePath: URL(string: "podcasts/e.mp3")),
      downloadedAt: downloaded
    ).save()

    try LocalEpisode(
      episodeID: "e",
      podcast: podcast,
      title: "New",
      duration: 90,
      track: Track(index: 1, startOffset: 0, duration: 90)
    ).save()

    #expect(try LocalEpisode.fetchAll().count == 1)
    let episode = try #require(try LocalEpisode.fetch(episodeID: "e"))
    #expect(episode.title == "New")
    #expect(episode.details == "Host")
    #expect(episode.isDownloaded)
    #expect(episode.track?.duration == 90)
    #expect(episode.downloadedAt == downloaded)

    try episode.delete()
    #expect(try LocalEpisode.fetch(episodeID: "e") == nil)
  }

  @Test func savingAPodcastAgainUpdatesIt() throws {
    try LocalPodcast(podcastID: "show", title: "Old").save()

    try LocalPodcast(podcastID: "show", title: "New", author: "Host").save()

    let podcast = try #require(try LocalPodcast.fetch(podcastID: "show"))
    #expect(podcast.title == "New")
    #expect(podcast.author == "Host")
  }

  /// A retry mustn't forget how often a download failed, or how big it is.
  @Test func queuingADownloadAgainKeepsItsFailuresAndSize() throws {
    let request = DownloadRequest(itemID: "book", kind: .book, title: "Book", size: 500)
    request.failureCount = DownloadRequest.maxFailures
    try request.save()

    try DownloadRequest(itemID: "book", kind: .book, title: "Renamed").save()

    #expect(try DownloadRequest.fetchAll().count == 1)
    let saved = try #require(try DownloadRequest.fetch(itemID: "book"))
    #expect(saved.title == "Renamed")
    #expect(saved.size == 500)
    #expect(saved.hasFailed)

    try saved.delete()
    #expect(try DownloadRequest.fetch(itemID: "book") == nil)
  }

  @Test func ebooksDownloadFirstThenTheOldest() {
    func request(_ id: String, _ kind: DownloadRequest.Kind, _ created: Double) -> DownloadRequest {
      DownloadRequest(itemID: id, kind: kind, title: id, createdAt: Date(timeIntervalSince1970: created))
    }

    let queue = [request("late", .book, 3), request("early", .episode, 1), request("ebook", .ebook, 2)].sorted()

    #expect(queue.map(\.itemID) == ["ebook", "early", "late"])
  }

  @Test func onlySessionsWithUnsentListeningAreSentOldestFirst() throws {
    func session(_ id: String, listened: Double, pending: Double, updated: Double) throws {
      try PlaybackSession(
        id: id,
        libraryItemID: id,
        startTime: 0,
        currentTime: 60,
        timeListening: listened,
        pendingListeningTime: pending,
        duration: 600,
        updatedAt: Date(timeIntervalSince1970: updated)
      ).save()
    }
    try session("sent", listened: 30, pending: 0, updated: 1)
    try session("newer", listened: 30, pending: 30, updated: 3)
    try session("older", listened: 10, pending: 10, updated: 2)
    try session("untouched", listened: 0, pending: 0, updated: 4)

    #expect(try PlaybackSession.fetchUnsynced().map(\.id) == ["older", "newer"])
    #expect(try PlaybackSession.fetchAll().map(\.id) == ["newer", "older", "sent"])
  }

  @Test func savingASessionAgainUpdatesThePositionOnly() throws {
    try PlaybackSession(id: "s", libraryItemID: "book", startTime: 5, currentTime: 60, duration: 600).save()

    try PlaybackSession(
      id: "s",
      libraryItemID: "book",
      startTime: 60,
      currentTime: 300,
      pendingListeningTime: 240,
      duration: 600
    ).save()

    let session = try #require(try PlaybackSession.fetch(id: "s"))
    #expect(session.startTime == 5)
    #expect(session.currentTime == 300)
    #expect(session.pendingListeningTime == 240)
    #expect(session.progress == 0.5)
  }

  @Test func aSessionStreamsUnlessTheTrackIsOnDevice() {
    let session = PlaybackSession(libraryItemID: "book", startTime: 0, currentTime: 0, duration: 0)
    let track = Track(index: 2, startOffset: 0, duration: 60)

    #expect(session.progress == 0)
    #expect(session.url(for: track) == nil)
    #expect(!session.isRemote)

    session.baseURL = URL(string: "https://example.invalid/session")
    #expect(session.url(for: track)?.absoluteString == "https://example.invalid/session/track/2")
    #expect(session.isRemote)
  }
}
