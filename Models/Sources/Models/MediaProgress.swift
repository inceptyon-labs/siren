import API
import CoreData
@preconcurrency import Foundation
import SwiftData

@Model
public final class MediaProgress {
  @Attribute(.unique) public var bookID: String
  public var id: String?
  public var lastPlayedAt: Date
  public var currentTime: TimeInterval
  public var duration: TimeInterval
  public var progress: Double
  public var playbackSpeed: Double?
  public var ebookProgress: Double?
  public var ebookLocation: String?
  public var isFinished: Bool
  public var startedAt: Date = Date()
  public var finishedAt: Date?
  public var lastUpdate: Date

  public var remaining: TimeInterval { max(0, duration - currentTime) }

  private var hasProgress: Bool { isFinished || progress > 0 || (ebookProgress ?? 0) > 0 }  // SIREN

  public init(
    bookID: String,
    id: String? = nil,
    lastPlayedAt: Date = Date(),
    currentTime: TimeInterval = 0,
    duration: TimeInterval = .infinity,
    progress: Double = 0,
    playbackSpeed: Double? = nil,
    ebookProgress: Double? = nil,
    ebookLocation: String? = nil,
    isFinished: Bool = false,
    startedAt: Date = Date(),
    finishedAt: Date? = nil,
    lastUpdate: Date = Date()
  ) {
    self.bookID = bookID
    self.id = id
    self.lastPlayedAt = lastPlayedAt
    self.currentTime = currentTime
    self.duration = duration
    self.progress = progress
    self.playbackSpeed = playbackSpeed
    self.ebookProgress = ebookProgress
    self.ebookLocation = ebookLocation
    self.isFinished = isFinished
    self.startedAt = startedAt
    self.finishedAt = finishedAt
    self.lastUpdate = lastUpdate
  }

  public convenience init(from apiProgress: User.MediaProgress) {
    var progress = apiProgress.progress
    var currentTime = apiProgress.currentTime

    if apiProgress.isFinished {
      progress = 1.0
      currentTime = apiProgress.duration ?? 0
    }

    let lastUpdate = Date(timeIntervalSince1970: TimeInterval(apiProgress.lastUpdate / 1000))
    let startedAt = Date(timeIntervalSince1970: TimeInterval(apiProgress.startedAt / 1000))

    self.init(
      bookID: apiProgress.episodeId ?? apiProgress.libraryItemId,
      id: apiProgress.id,
      lastPlayedAt: lastUpdate,
      currentTime: currentTime,
      duration: apiProgress.duration ?? 0,
      progress: progress,
      ebookProgress: apiProgress.ebookProgress,
      ebookLocation: apiProgress.ebookLocation,
      isFinished: apiProgress.isFinished,
      startedAt: startedAt,
      finishedAt: apiProgress.finishedAt.map { Date(timeIntervalSince1970: TimeInterval($0 / 1000)) },
      lastUpdate: lastUpdate
    )
  }
}

@MainActor
extension MediaProgress {
  private static var cache: [String: Double] = initialize()

  public static func initialize() -> [String: Double] {
    do {
      let allProgress = try fetchAll()
      return Dictionary(
        allProgress.map {
          if $0.progress > 0 {
            return ($0.bookID, $0.progress)
          } else {
            return ($0.bookID, $0.ebookProgress ?? 0)
          }
        },
        uniquingKeysWith: { first, _ in first }
      )
    } catch {
      return [:]
    }
  }

  public static func progress(for bookID: String) -> Double { cache[bookID, default: 0] }

  public static func reloadCache() {
    cache = initialize()
  }
}

@MainActor
extension MediaProgress {
  public static func fetchAll() throws -> [MediaProgress] {
    let context = ModelContextProvider.shared.context
    let descriptor = FetchDescriptor<MediaProgress>(
      sortBy: [SortDescriptor(\.lastPlayedAt, order: .reverse)]
    )
    let results = try context.fetch(descriptor)
    return results
  }

  public static func fetch(bookID: String) throws -> MediaProgress? {
    let context = ModelContextProvider.shared.context
    let predicate = #Predicate<MediaProgress> { progress in
      progress.bookID == bookID
    }
    let descriptor = FetchDescriptor<MediaProgress>(predicate: predicate)
    let results = try context.fetch(descriptor)

    return results.first
  }

  public func update(from apiProgress: User.MediaProgress) {
    let remoteDuration = apiProgress.duration ?? 0
    let keepsLocalDuration = remoteDuration <= 0 && duration > 0 && duration.isFinite
    let resolvedDuration = keepsLocalDuration ? duration : remoteDuration

    var remoteProgress = apiProgress.progress
    var remoteCurrentTime = apiProgress.currentTime

    if apiProgress.isFinished {
      remoteProgress = 1.0
      remoteCurrentTime = resolvedDuration
    } else if keepsLocalDuration {
      remoteProgress = min(1, remoteCurrentTime / resolvedDuration)
    }

    let remoteLastUpdate = Date(timeIntervalSince1970: TimeInterval(apiProgress.lastUpdate / 1000))
    let remoteStartedAt = Date(timeIntervalSince1970: TimeInterval(apiProgress.startedAt / 1000))
    let remoteFinishedAt = apiProgress.finishedAt.map { Date(timeIntervalSince1970: TimeInterval($0 / 1000)) }

    id = apiProgress.id
    duration = resolvedDuration
    startedAt = remoteStartedAt

    if finishedAt == nil {
      finishedAt = remoteFinishedAt
    }

    if remoteLastUpdate > lastUpdate {
      if remoteCurrentTime != currentTime {
        PlaybackHistory.record(
          itemID: bookID,
          action: .sync,
          position: remoteCurrentTime
        )
      }

      lastPlayedAt = remoteLastUpdate
      currentTime = remoteCurrentTime
      progress = remoteProgress
      ebookProgress = apiProgress.ebookProgress
      ebookLocation = apiProgress.ebookLocation
      isFinished = apiProgress.isFinished
      finishedAt = remoteFinishedAt
      lastUpdate = remoteLastUpdate
    }
  }

  public func save() throws {
    let context = ModelContextProvider.shared.context

    // SIREN: a row of the account that was active before a switch stays with that account
    if let modelContext, modelContext !== context { return try modelContext.save() }

    if let existingProgress = try MediaProgress.fetch(bookID: bookID) {
      existingProgress.id = id
      existingProgress.lastPlayedAt = lastPlayedAt
      existingProgress.currentTime = currentTime
      existingProgress.duration = duration
      existingProgress.progress = progress
      existingProgress.ebookProgress = ebookProgress
      existingProgress.ebookLocation = ebookLocation
      existingProgress.isFinished = isFinished
      existingProgress.finishedAt = finishedAt
      existingProgress.lastUpdate = lastUpdate
      existingProgress.playbackSpeed = playbackSpeed
    } else {
      context.insert(self)
    }

    // SIREN: before the save, so the screen shows the current position even if it fails
    if progress > 0 {
      MediaProgress.cache[bookID] = progress
    } else if let progress = ebookProgress {
      MediaProgress.cache[bookID] = progress
    }

    try context.save()  // SIREN
  }

  public func delete() throws {
    let context = modelContext ?? ModelContextProvider.shared.context  // SIREN: see save()
    context.delete(self)
    if context === ModelContextProvider.shared.context {  // SIREN
      MediaProgress.cache.removeValue(forKey: self.bookID)
    }
    try context.save()  // SIREN: after the cache, which changes even if this fails
  }

  public static func getOrCreate(
    for bookID: String,
    duration: TimeInterval
  ) throws
    -> MediaProgress
  {
    if let existingProgress = try MediaProgress.fetch(bookID: bookID) {
      if duration > 0 {
        existingProgress.duration = duration
      }
      return existingProgress
    } else {
      let newProgress = MediaProgress(
        bookID: bookID,
        id: nil,
        duration: duration
      )
      try newProgress.save()
      return newProgress
    }
  }

  public static func updateProgress(
    for bookID: String,
    currentTime: TimeInterval,
    duration: TimeInterval,
    progress: Double,
    lastUpdate: Date = Date()
  ) throws {
    defer { cache[bookID] = progress }  // SIREN: even if the save fails
    if let existingProgress = try MediaProgress.fetch(bookID: bookID) {
      existingProgress.currentTime = currentTime
      existingProgress.duration = duration
      existingProgress.progress = progress
      existingProgress.lastUpdate = lastUpdate
      existingProgress.isFinished = progress >= 1.0
      try existingProgress.save()
    } else {
      let newProgress = MediaProgress(
        bookID: bookID,
        id: nil,
        lastPlayedAt: Date(),
        currentTime: currentTime,
        duration: duration,
        progress: progress,
        isFinished: progress >= 1.0,
        lastUpdate: lastUpdate
      )
      try newProgress.save()
    }
  }

  public static func updateEbookProgress(
    for bookID: String,
    ebookProgress: Double,
    ebookLocation: String? = nil
  ) throws {
    if let existingProgress = try MediaProgress.fetch(bookID: bookID) {
      existingProgress.ebookProgress = ebookProgress
      existingProgress.ebookLocation = ebookLocation
      existingProgress.lastUpdate = Date()
      try existingProgress.save()

      if existingProgress.progress == 0 {
        cache[bookID] = ebookProgress
      }
    } else {
      let newProgress = MediaProgress(
        bookID: bookID,
        id: nil,
        lastPlayedAt: Date(),
        ebookProgress: ebookProgress,
        ebookLocation: ebookLocation,
        lastUpdate: Date()
      )
      try newProgress.save()
      cache[bookID] = ebookProgress
    }
  }

  public static func markAsFinished(for bookID: String) throws {
    if let existingProgress = try MediaProgress.fetch(bookID: bookID) {
      existingProgress.progress = 1.0
      existingProgress.currentTime = existingProgress.duration
      existingProgress.isFinished = true
      existingProgress.finishedAt = Date()
      existingProgress.lastUpdate = Date()
      try existingProgress.save()
    } else {
      let newProgress = MediaProgress(
        bookID: bookID,
        duration: 0,
        progress: 1.0,
        isFinished: true,
        finishedAt: Date()
      )
      try newProgress.save()
    }
    cache[bookID] = 1.0
  }

  // SIREN: true for a finished mark or reading progress saved here while the server couldn't be reached.
  // The listening position doesn't count, because playback sessions send it.
  private func isAhead(of apiProgress: User.MediaProgress) -> Bool {
    guard Int(lastUpdate.timeIntervalSince1970) > apiProgress.lastUpdate / 1000 else { return false }
    if isFinished, !apiProgress.isFinished { return true }
    guard let ebookProgress, ebookProgress > 0 else { return false }
    if let ebookLocation, ebookLocation != apiProgress.ebookLocation { return true }
    return ebookProgress != apiProgress.ebookProgress
  }

  /// Returns the rows holding progress that never reached the server, for the caller to send.
  @MainActor
  @discardableResult  // SIREN
  public static func syncFromAPI(userData: User, currentPlayingBookID: String? = nil) throws -> [MediaProgress] {
    let context = ModelContextProvider.shared.context

    let allLocalProgress = try MediaProgress.fetchAll()
    let remoteBookIDs = Set(userData.mediaProgress.map { $0.episodeId ?? $0.libraryItemId })
    let pendingSessionBookIDs = Set(
      (try? PlaybackSession.fetchUnsynced())?.map { $0.episodeID ?? $0.libraryItemID } ?? []
    )
    var progressMap = Dictionary(
      allLocalProgress.map { ($0.bookID, $0) },
      uniquingKeysWith: { first, _ in first }
    )

    var unsent: [MediaProgress] = []  // SIREN
    for apiProgress in userData.mediaProgress {
      let bookID = apiProgress.episodeId ?? apiProgress.libraryItemId

      let item: MediaProgress
      if let existing = progressMap[bookID] {
        // SIREN
        if bookID != currentPlayingBookID, !pendingSessionBookIDs.contains(bookID), existing.isAhead(of: apiProgress) {
          unsent.append(existing)
        }
        existing.update(from: apiProgress)
        item = existing
      } else {
        let remote = MediaProgress(from: apiProgress)
        context.insert(remote)
        progressMap[bookID] = remote
        item = remote
      }

      if item.progress > 0 {
        cache[bookID] = item.progress
      } else if let progress = item.ebookProgress {
        cache[bookID] = progress
      }
    }

    for localProgress in allLocalProgress {
      if !remoteBookIDs.contains(localProgress.bookID) {
        if let currentPlayingBookID, localProgress.bookID == currentPlayingBookID {
          continue
        }

        if pendingSessionBookIDs.contains(localProgress.bookID) {
          continue
        }

        // SIREN: only the server gives a row its id, so this one was made here and never got there
        if localProgress.id == nil, localProgress.hasProgress {
          unsent.append(localProgress)
          continue
        }

        context.delete(localProgress)
        cache.removeValue(forKey: localProgress.bookID)
      }
    }

    try context.save()  // SIREN
    return unsent
  }
}
