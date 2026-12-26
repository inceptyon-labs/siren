import Foundation
import Nuke
import OSLog
import UIKit
import WidgetKit

struct PhonePlayback {
  let bookID: String
  let currentTime: Double
  let isPlaying: Bool
  let savedAt: Date

  init?(dictionary: [String: Any]) {
    guard let bookID = dictionary["bookID"] as? String,
      let currentTime = dictionary["currentTime"] as? Double,
      let isPlaying = dictionary["isPlaying"] as? Bool,
      let savedAt = dictionary["savedAt"] as? Double
    else { return nil }

    self.bookID = bookID
    self.currentTime = currentTime
    self.isPlaying = isPlaying
    self.savedAt = Date(timeIntervalSince1970: savedAt)
  }
}

/// Shows the iPhone's book, or else the next one to continue, on the watch face.
final class WatchComplicationUpdater {
  var chapterProgress: Double?
  private var currentBook: WatchBook?
  private var currentBookChapterStarts: [Double] = []
  private var currentBookChapterTitles: [String] = []
  private var loadingCoverBookID: String?
  private var phonePlayback: PhonePlayback?
  private let phonePlaybackMaxAge: TimeInterval = 3600

  func updateCurrentBook(_ dictionary: [String: Any]?) {
    currentBook = dictionary.flatMap { WatchBook(dictionary: $0) }
    currentBookChapterStarts = dictionary?["chapterStarts"] as? [Double] ?? []
    currentBookChapterTitles = dictionary?["chapterTitles"] as? [String] ?? []
  }

  @discardableResult
  func updatePhonePlayback(_ dictionary: [String: Any]?) -> Bool {
    let latestPhonePlayback = dictionary.flatMap { PhonePlayback(dictionary: $0) }
    guard (latestPhonePlayback?.savedAt ?? .distantFuture) >= (phonePlayback?.savedAt ?? .distantPast) else {
      return false
    }

    phonePlayback = latestPhonePlayback
    return true
  }

  func update(next: WatchBook?, playbackRate: Float) {
    if PlayerManager.shared.isPlayingOnWatch {
      return
    }

    if var book = currentBook ?? next {
      book.currentTime = WatchPositionStore.shared.progress[book.id] ?? book.currentTime
      let playback = phonePlayback?.bookID == book.id && phonePlayback?.isPlaying == true ? phonePlayback : nil
      let isCurrentBook = book.id == currentBook?.id
      let chapterStarts = isCurrentBook ? currentBookChapterStarts : book.chapters.map(\.start)
      let chapterTitles = isCurrentBook ? currentBookChapterTitles : book.chapters.map(\.title)
      let state = WatchComplicationState(
        bookTitle: book.title,
        progress: book.progress,
        chapterProgress: chapterProgress,
        currentTime: playback?.currentTime ?? book.currentTime,
        duration: book.duration,
        isPlaying: playback?.isPlaying ?? false,
        savedAt: playback?.savedAt,
        playbackRate: Double(playbackRate),
        chapterStarts: chapterStarts.isEmpty ? nil : chapterStarts,
        playbackExpiresAt: playback?.savedAt.addingTimeInterval(phonePlaybackMaxAge),
        bookID: book.id,
        chapterTitles: chapterTitles.isEmpty ? nil : chapterTitles
      )
      WatchComplicationStorage.save(state)
      updateCover(bookID: book.id, coverURL: book.coverURL)
    } else {
      WatchComplicationStorage.clear()
    }
    WidgetCenter.shared.reloadAllTimelines()
  }

  func updateCover(bookID: String, coverURL: URL?) {
    guard let coverURL, loadingCoverBookID != bookID, !WatchComplicationStorage.hasCover(for: bookID) else { return }

    loadingCoverBookID = bookID
    Task {
      defer { loadingCoverBookID = nil }

      let request = ImageRequest(
        url: coverURL,
        processors: [ImageProcessors.Resize(size: CGSize(width: 100, height: 100), unit: .pixels, crop: true)]
      )
      do {
        let image = try await ImagePipeline.shared.image(for: request)
        guard let data = image.jpegData(compressionQuality: 0.8) else { return }
        WatchComplicationStorage.saveCover(data, for: bookID)
      } catch {
        AppLogger.watchConnectivity.error("Failed to load complication cover for \(bookID): \(error)")
        return
      }

      WidgetCenter.shared.reloadAllTimelines()
    }
  }
}
