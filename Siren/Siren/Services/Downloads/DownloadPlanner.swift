import API
import Foundation
import Logging
import Models

/// Works out which files an item needs from the server, and saves the record they belong to.
enum DownloadPlanner {
  private struct ServerContext {
    let serverID: String
    let serverURL: URL
    let credentials: Credentials
    let customHeaders: [String: String]
  }

  static func planBook(
    itemID: String,
    kind: DownloadRequest.Kind
  ) async throws -> (files: [DownloadFile], totalBytes: Int64) {
    let serverID = Audiobookshelf.shared.authentication.server?.id  // SIREN
    let book = try await Audiobookshelf.shared.books.fetch(id: itemID)
    let context = try await currentServerContext()
    try checkActiveProfile(is: serverID)  // SIREN

    let serverHasAudio = book.mediaType.contains(.audiobook) && !(book.tracks ?? []).isEmpty
    let serverHasEbook = book.mediaType.contains(.ebook)

    let wantsAudio = kind == .book && serverHasAudio
    let wantsEbook = (kind == .book || kind == .ebook) && serverHasEbook

    guard wantsAudio || wantsEbook else {
      AppLogger.download.error("Nothing to download for book \(itemID)")
      throw URLError(.badURL)
    }

    logFailedSave(to: AppLogger.download) { try LocalBook(from: book).save() }  // SIREN

    var files: [DownloadFile] = []

    if wantsEbook, let ebookURL = book.ebookURL {
      files.append(try ebookFile(of: book, itemID: itemID, at: ebookURL, context: context))
    }

    if wantsAudio {
      files += try audioFiles(of: book, itemID: itemID, context: context)
    }

    let totalBytes = files.reduce(0) { $0 + $1.expectedSize }

    guard !files.isEmpty else {
      AppLogger.download.error("Planned no files for book: \(itemID)")
      throw URLError(.badURL)
    }

    AppLogger.download.info("Planned \(files.count) file(s), \(totalBytes.formattedByteSize) for book: \(itemID)")
    return (files, totalBytes)
  }

  private static func ebookFile(
    of book: Book,
    itemID: String,
    at ebookURL: URL,
    context: ServerContext
  ) throws -> DownloadFile {
    // SIREN: the extension comes from the server, so only a plain one is used
    let ext =
      book.media.ebookFile?.metadata.ext.safeFileExtension
      ?? ebookURL.pathExtension.safeFileExtension
      ?? ".epub"

    let directoryPath = DownloadStorage.ebookPath(serverID: context.serverID, bookID: itemID)
    try DownloadStorage.prepareDownloadDirectory(
      DownloadStorage.ebookDirectory(serverID: context.serverID, bookID: itemID)
    )

    return makeFile(
      url: ebookURL,
      relativePath: "\(directoryPath)/\(itemID.safePathComponent)\(ext)",
      expectedSize: book.media.ebookFile?.metadata.size ?? 0,
      context: context
    )
  }

  private static func audioFiles(
    of book: Book,
    itemID: String,
    context: ServerContext
  ) throws -> [DownloadFile] {
    let directoryPath = DownloadStorage.audiobookPath(serverID: context.serverID, bookID: itemID)
    try DownloadStorage.prepareDownloadDirectory(
      DownloadStorage.audiobookDirectory(serverID: context.serverID, bookID: itemID)
    )

    var files: [DownloadFile] = []
    for apiTrack in book.tracks ?? [] {
      guard let ino = apiTrack.ino else {
        AppLogger.download.error("Track \(apiTrack.index) has no file id for book: \(itemID)")
        throw URLError(.badServerResponse)
      }

      let trackURL = context.serverURL.appendingPathComponent(
        "api/items/\(itemID)/file/\(ino)/download"
      )

      files.append(
        makeFile(
          url: trackURL,
          relativePath: "\(directoryPath)/\(apiTrack.index)\(apiTrack.sanitizedExt)",
          expectedSize: apiTrack.metadata?.size ?? 0,
          context: context
        )
      )
    }
    return files
  }

  static func planEpisode(
    episodeID: String,
    podcastID: String
  ) async throws -> (files: [DownloadFile], totalBytes: Int64) {
    let serverID = Audiobookshelf.shared.authentication.server?.id  // SIREN
    let podcast = try await Audiobookshelf.shared.podcasts.fetch(id: podcastID)
    let context = try await currentServerContext()
    try checkActiveProfile(is: serverID)  // SIREN

    saveEpisodeRecord(podcast: podcast, podcastID: podcastID, episodeID: episodeID)

    guard let apiEpisode = podcast.media.episodes?.first(where: { $0.id == episodeID }) else {
      AppLogger.download.error("Episode not found: \(episodeID)")
      throw URLError(.badURL)
    }

    guard let audioTrack = apiEpisode.audioTrack, let ino = audioTrack.ino else {
      AppLogger.download.error("No audio track for episode: \(episodeID)")
      throw URLError(.badURL)
    }

    let directoryPath = DownloadStorage.episodePath(
      serverID: context.serverID,
      podcastID: podcastID,
      episodeID: episodeID
    )
    try DownloadStorage.prepareDownloadDirectory(
      DownloadStorage.episodeDirectory(
        serverID: context.serverID,
        podcastID: podcastID,
        episodeID: episodeID
      )
    )

    let expectedSize = audioTrack.metadata?.size ?? apiEpisode.size ?? 0
    let trackURL = context.serverURL.appendingPathComponent(
      "api/items/\(podcastID)/file/\(ino)/download"
    )

    let file = makeFile(
      url: trackURL,
      relativePath: "\(directoryPath)/0\(audioTrack.sanitizedExt)",
      expectedSize: expectedSize,
      context: context
    )

    AppLogger.download.info("Planned \(expectedSize.formattedByteSize) for episode: \(episodeID)")
    return ([file], expectedSize)
  }

  private static func saveEpisodeRecord(podcast: Podcast, podcastID: String, episodeID: String) {
    guard
      let apiEpisode = podcast.media.episodes?.first(where: { $0.id == episodeID }),
      let audioTrack = apiEpisode.audioTrack, audioTrack.ino != nil
    else { return }

    let ext = audioTrack.sanitizedExt
    let fileSize = audioTrack.metadata?.size ?? apiEpisode.size ?? 0

    logFailedSave(to: AppLogger.download) { try LocalPodcast(from: podcast).save() }  // SIREN
    guard let localPodcast = try? LocalPodcast.fetch(podcastID: podcastID) else { return }

    let localEpisode = LocalEpisode(
      episodeID: episodeID,
      podcast: localPodcast,
      title: apiEpisode.title,
      duration: apiEpisode.duration ?? 0,
      season: apiEpisode.season,
      episode: apiEpisode.episode,
      episodeDescription: apiEpisode.description,
      publishedAt: apiEpisode.publishedAt.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) },
      coverURL: podcast.coverURL(),
      track: Track(
        index: 0,
        startOffset: 0,
        duration: apiEpisode.duration ?? 0,
        filename: audioTrack.metadata?.filename,
        ext: ext,
        size: fileSize,
        relativePath: nil
      ),
      chapters: (apiEpisode.chapters ?? []).map {
        Chapter(id: $0.id, start: $0.start, end: $0.end, title: $0.title)
      }
    )
    logFailedSave(to: AppLogger.download) { try localEpisode.save() }  // SIREN
  }

  private static func currentServerContext() async throws -> ServerContext {
    guard
      let server = Audiobookshelf.shared.authentication.server,
      let serverURL = Audiobookshelf.shared.authentication.serverURL,
      let credentials = try? await server.freshToken
    else {
      AppLogger.download.error("Missing authentication credentials")
      throw URLError(.userAuthenticationRequired)
    }
    return ServerContext(
      serverID: server.id,
      serverURL: serverURL,
      credentials: credentials,
      customHeaders: server.customHeaders
    )
  }

  // SIREN: another profile can become active while a request is waiting
  static func checkActiveProfile(is serverID: String?) throws {
    guard Audiobookshelf.shared.authentication.server?.id == serverID else { throw CancellationError() }
  }

  /// The headers are the ones of the server that `url` is on, which may no longer be the active one.
  static func authorizedRequest(
    url: URL,
    credentials: Credentials,
    customHeaders: [String: String]
  ) -> URLRequest {
    var request = URLRequest(url: url)
    request.setValue(credentials.bearer, forHTTPHeaderField: "Authorization")
    for (key, value) in customHeaders {
      request.setValue(value, forHTTPHeaderField: key)
    }
    return request
  }

  private static func makeFile(
    url: URL,
    relativePath: String,
    expectedSize: Int64,
    context: ServerContext
  ) -> DownloadFile {
    DownloadFile(
      request: authorizedRequest(
        url: url,
        credentials: context.credentials,
        customHeaders: context.customHeaders
      ),
      expectedSize: expectedSize,
      relativePath: relativePath,
      destination: DownloadStorage.appGroupContainer.appendingPathComponent(relativePath)
    )
  }
}

extension AudioTrack {
  var sanitizedExt: String {
    switch mimeType?.lowercased() {
    case "audio/mpeg": return ".mp3"
    case "audio/mp4", "audio/x-m4a": return ".m4a"
    case "audio/ogg": return ".ogg"
    case "audio/flac": return ".flac"
    case "audio/aac": return ".aac"
    case "audio/x-aiff": return ".aiff"
    case "audio/webm": return ".webm"
    case "audio/wav", "audio/x-wav": return ".wav"
    case "audio/x-caf": return ".caf"
    case "audio/opus": return ".opus"
    default: break
    }

    switch codec?.lowercased() {
    case "mp3": return ".mp3"
    case "aac", "alac": return ".m4a"
    case "opus": return ".opus"
    case "vorbis": return ".ogg"
    case "flac": return ".flac"
    case let codec where codec?.hasPrefix("pcm") == true: return ".wav"
    default: break
    }

    return metadata?.ext?.safeFileExtension ?? ".mp3"  // SIREN: server text, only a plain extension
  }
}
