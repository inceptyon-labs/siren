import API
import CoreData
@preconcurrency import Foundation
import SwiftData

@Model
public final class Bookmark {
  public enum Status: String, Codable {
    case pending
    case synced
    case failed
  }

  public enum Error: Swift.Error {
    case notFound
  }

  public var bookID: String
  public var time: Int
  public var title: String
  public var createdAt: Date
  public var status: Status = Status.synced

  public init(
    bookID: String,
    time: Int,
    title: String,
    createdAt: Date = Date(),
    status: Status = .pending
  ) {
    self.bookID = bookID
    self.time = time
    self.title = title
    self.createdAt = createdAt
    self.status = status
  }

  public convenience init(from apiBookmark: User.Bookmark) {
    self.init(
      bookID: apiBookmark.bookID,
      time: Int(apiBookmark.time),
      title: apiBookmark.title,
      createdAt: Date(timeIntervalSince1970: TimeInterval(apiBookmark.createdAt / 1000)),
      status: .synced
    )
  }
}

@MainActor
extension Bookmark {
  public static func fetchAll() throws -> [Bookmark] {
    let context = ModelContextProvider.shared.context
    let descriptor = FetchDescriptor<Bookmark>(
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    let results = try context.fetch(descriptor)
    return results
  }

  public static func fetch(bookID: String) throws -> [Bookmark] {
    let context = ModelContextProvider.shared.context
    let predicate = #Predicate<Bookmark> { bookmark in
      bookmark.bookID == bookID
    }
    let descriptor = FetchDescriptor<Bookmark>(
      predicate: predicate,
      sortBy: [SortDescriptor(\.time)]
    )
    let results = try context.fetch(descriptor)
    return results
  }

  /// How a bookmark waiting to be deleted on the server is remembered.
  public static func pendingKey(bookID: String, time: Int) -> String { "\(bookID)|\(time)" }

  public static func fetch(bookID: String, time: Int) throws -> Bookmark? {
    let context = ModelContextProvider.shared.context
    let predicate = #Predicate<Bookmark> { bookmark in
      bookmark.bookID == bookID && bookmark.time == time
    }
    let descriptor = FetchDescriptor<Bookmark>(predicate: predicate)
    let results = try context.fetch(descriptor)
    return results.first
  }

  public func save() throws {
    let context = ModelContextProvider.shared.context

    // SIREN: a bookmark of the account that was active before a switch stays with that account
    if let modelContext, modelContext !== context { return try modelContext.save() }

    if let existingBookmark = try Bookmark.fetch(bookID: self.bookID, time: self.time) {
      existingBookmark.title = self.title
      existingBookmark.createdAt = self.createdAt
    } else {
      context.insert(self)
    }

    try context.save()  // SIREN
  }

  public func delete() throws {
    let context = modelContext ?? ModelContextProvider.shared.context  // SIREN: see save()
    context.delete(self)
    try context.save()  // SIREN
  }

  /// Takes in the server's bookmarks. A local one with a change not sent yet keeps it, and one
  /// deleted here but not yet on the server (`deleted`, keys from `pendingKey`) stays deleted.
  public static func syncFromAPI(userData: User, deleted: Set<String> = []) throws {
    let context = ModelContextProvider.shared.context

    // SIREN: read once; a fetch for each of the server's bookmarks blocks the main thread
    var saved = Dictionary(
      try Bookmark.fetchAll().map { (pendingKey(bookID: $0.bookID, time: $0.time), $0) },
      uniquingKeysWith: { first, _ in first }
    )

    for apiBookmark in userData.bookmarks {
      let remote = Bookmark(from: apiBookmark)
      let key = pendingKey(bookID: remote.bookID, time: remote.time)  // SIREN

      if let local = saved[key] {  // SIREN
        // SIREN: a pending or failed edit is the newer copy
        guard local.status == .synced else { continue }
        local.title = remote.title
        local.createdAt = remote.createdAt
      } else if !deleted.contains(key) {  // SIREN
        context.insert(remote)
        saved[key] = remote  // SIREN
      }
    }

    try context.save()  // SIREN
  }
}
