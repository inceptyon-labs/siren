import Foundation

extension WatchBook {
  /// A book with the tracks and the session that the iPhone prepared.
  init?(session response: [String: Any]) {
    guard let id = response["id"] as? String,
      let title = response["title"] as? String,
      let duration = response["duration"] as? Double,
      let tracksData = response["tracks"] as? [[String: Any]],
      let chaptersData = response["chapters"] as? [[String: Any]]
    else {
      return nil
    }

    let tracks = tracksData.compactMap { dict -> WatchTrack? in
      guard let index = dict["index"] as? Int,
        let trackDuration = dict["duration"] as? Double
      else { return nil }
      let url = (dict["url"] as? String).flatMap { URL(string: $0) }
      return WatchTrack(
        index: index,
        duration: trackDuration,
        size: dict["size"] as? Int64,
        ext: dict["ext"] as? String,
        url: url,
        relativePath: nil
      )
    }

    let chapters = chaptersData.compactMap { dict -> WatchChapter? in
      guard let chapterID = dict["id"] as? Int,
        let chapterTitle = dict["title"] as? String,
        let start = dict["start"] as? Double,
        let end = dict["end"] as? Double
      else { return nil }
      return WatchChapter(id: chapterID, title: chapterTitle, start: start, end: end)
    }

    let coverURL = (response["coverURL"] as? String).flatMap { URL(string: $0) }

    self.init(
      id: id,
      podcastID: response["podcastID"] as? String,
      sessionID: response["sessionID"] as? String,
      serverID: response["serverID"] as? String,  // SIREN
      title: title,
      authorName: response["authorName"] as? String,
      coverURL: coverURL,
      duration: duration,
      chapters: chapters,
      tracks: tracks,
      currentTime: response["currentTime"] as? Double ?? 0
    )
  }
}
