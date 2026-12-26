import API
import Foundation
import Logging
import Models

/// What the Watch is told: positions, Continue Listening, home sections and what's playing here.
extension WatchConnectivityManager {
  func syncProgress(_ bookID: String, chapterProgress: Double? = nil, isPlaying: Bool = false) {
    guard let current = try? MediaProgress.fetch(bookID: bookID) else { return }

    var progress = context["progress"] as? [String: Double] ?? [:]
    progress[bookID] = current.currentTime

    var progressUpdatedAt = context["progressUpdatedAt"] as? [String: Double] ?? [:]
    progressUpdatedAt[bookID] = current.lastUpdate.timeIntervalSince1970

    context["progress"] = progress
    context["progressUpdatedAt"] = progressUpdatedAt

    if let chapterProgress {
      context["chapterProgress"] = chapterProgress
    } else {
      context.removeValue(forKey: "chapterProgress")
    }

    let wasPlaying = isPhonePlaying
    context["nowPlaying"] = [
      "bookID": bookID,
      "currentTime": current.currentTime,
      "isPlaying": isPlaying,
      "savedAt": Date().timeIntervalSince1970,
    ]

    updateContext()

    if wasPlaying != isPlaying {
      transferComplicationUpdate()
    } else if isPlaying, needsComplicationRefresh(currentTime: current.currentTime) {
      transferComplicationUpdate()
    } else if isPlaying, (context["playbackRate"] as? Float) != lastComplicationTransfer?.rate {
      scheduleRateTransfer()
    }
  }

  func syncContinueListening(_ entities: Personalized.Section.Entities) {
    switch entities {
    case .books(let books):
      syncContinueListening(books: books)
    case .episodes(let podcasts):
      syncContinueListening(episodes: podcasts)
    default:
      break
    }
  }

  func syncContinueListening(books: [Book] = [], episodes: [Podcast] = []) {
    let allProgress = (try? MediaProgress.fetchAll()) ?? []
    let progressByBookID = Dictionary(
      allProgress.map { ($0.bookID, $0) },
      uniquingKeysWith: { first, _ in first }
    )

    let items = books.map { WatchPayload.bookItem($0) } + WatchPayload.episodeItems(episodes)
    let continueListening = Array(items.prefix(5))

    var progress: [String: Double] = [:]
    var progressUpdatedAt: [String: Double] = [:]
    for id in continueListening.compactMap({ $0["id"] as? String }) + watchDownloadedBookIDs {
      guard let mediaProgress = progressByBookID[id] else { continue }
      progress[id] = mediaProgress.currentTime
      progressUpdatedAt[id] = mediaProgress.lastUpdate.timeIntervalSince1970
    }

    context["continueListening"] = continueListening
    context["progress"] = progress
    context["progressUpdatedAt"] = progressUpdatedAt
    updateContext()

    AppLogger.watchConnectivity.info(
      "Synced \(continueListening.count) continue listening books"
    )
  }

  func refreshContinueListening() {
    guard let serverID = WatchSignIn.activeServerID else { return }
    Task {
      do {
        let personalized = try await Audiobookshelf.shared.libraries.fetchPersonalized()
        guard WatchSignIn.activeServerID == serverID else { return }  // another profile's books by now

        for section in personalized.sections {
          if section.id == "continue-listening" {
            syncContinueListening(section.entities)
            AppLogger.watchConnectivity.info("Refreshed continue listening from server on watch request")
            break
          }
        }
      } catch {
        AppLogger.watchConnectivity.error("Failed to fetch personalized data for watch refresh: \(error)")
      }
    }
  }

  func refreshProgress() {
    let continueListening = context["continueListening"] as? [[String: Any]] ?? []
    var progress: [String: Double] = [:]
    var progressUpdatedAt: [String: Double] = [:]

    let allProgress = (try? MediaProgress.fetchAll()) ?? []
    let progressByBookID = Dictionary(
      allProgress.map { ($0.bookID, $0) },
      uniquingKeysWith: { first, _ in first }
    )

    var bookIDs = continueListening.compactMap { $0["id"] as? String }
    bookIDs.append(contentsOf: watchDownloadedBookIDs)
    if let currentID = PlayerManager.shared.current?.id {
      bookIDs.append(currentID)
    }

    for bookID in bookIDs {
      guard let mediaProgress = progressByBookID[bookID] else { continue }
      progress[bookID] = mediaProgress.currentTime
      progressUpdatedAt[bookID] = mediaProgress.lastUpdate.timeIntervalSince1970
    }

    context["progress"] = progress
    context["progressUpdatedAt"] = progressUpdatedAt
    updateContext()
  }

  /// Tells the Watch which of its listening the server has, so it stops keeping it.
  func confirmLocalSessions(_ synced: [String: Double]) {
    context["syncedLocalSessions"] = synced
    refreshProgress()
  }

  var isPhonePlaying: Bool {
    (context["nowPlaying"] as? [String: Any])?["isPlaying"] as? Bool ?? false
  }

  func syncHomeSections(sections: [Personalized.Section], enabledSections: [HomeSection]) {
    let excludedIDs: Set<String> = ["continue-listening", "continue-reading"]

    var bookCountByID: [String: Int] = [:]
    for section in sections {
      guard !excludedIDs.contains(section.id) else { continue }
      let count: Int
      switch section.entities {
      case .books(let books): count = books.count
      case .episodes(let podcasts), .podcasts(let podcasts): count = podcasts.count
      default: continue
      }
      guard count > 0 else { continue }
      bookCountByID[section.id] = count
    }

    var sectionMetadata: [[String: Any]] = []
    for sectionCase in enabledSections {
      guard let count = bookCountByID[sectionCase.rawValue] else { continue }
      sectionMetadata.append([
        "id": sectionCase.rawValue,
        "name": sectionCase.displayName,
        "count": count,
      ])
    }

    context["homeSections"] = sectionMetadata
    updateContext()
  }

  func sendPlaybackRate(_ rate: Float?) {
    let wasPlaying = isPhonePlaying

    if let rate {
      context["playbackRate"] = rate
      context["hasCurrentBook"] = true
    } else {
      context.removeValue(forKey: "playbackRate")
      context.removeValue(forKey: "hasCurrentBook")
      context.removeValue(forKey: "chapterProgress")
      context.removeValue(forKey: "currentBook")

      if var nowPlaying = context["nowPlaying"] as? [String: Any] {
        nowPlaying["isPlaying"] = false
        nowPlaying["savedAt"] = Date().timeIntervalSince1970
        context["nowPlaying"] = nowPlaying
      }
    }

    updateContext()

    if wasPlaying != isPhonePlaying {
      transferComplicationUpdate()
    }
  }

  func sendCurrentBook(
    id: String,
    title: String,
    author: String?,
    coverURL: URL?,
    duration: TimeInterval,
    chapterStarts: [Double] = [],
    chapterTitles: [String] = []
  ) {
    let remoteCoverURL =
      coverURL?.isFileURL == false
      ? coverURL : Audiobookshelf.shared.authentication.serverURL?.appendingPathComponent("api/items/\(id)/cover")

    var currentBook: [String: Any] = [
      "id": id,
      "title": title,
      "duration": duration,
      "chapterStarts": chapterStarts,
      "chapterTitles": chapterTitles,
    ]
    currentBook["author"] = author
    currentBook["coverURL"] = WatchPayload.compatibleCoverURL(from: remoteCoverURL)
    context["currentBook"] = currentBook
    updateContext()
  }

  func syncCachedDataToWatch() {
    guard let personalized = Audiobookshelf.shared.libraries.getCachedPersonalized() else {
      AppLogger.watchConnectivity.info("No cached personalized data to sync to watch")
      return
    }

    for section in personalized.sections {
      if section.id == "continue-listening" {
        syncContinueListening(section.entities)
        AppLogger.watchConnectivity.info(
          "Synced cached continue listening to watch on activation"
        )
        break
      }
    }

    syncHomeSections(
      sections: personalized.sections,
      enabledSections: UserPreferences.shared.homeSections
    )
  }
}
