import API
import Observation
import SirenKit
import SwiftUI

/// A book as the lists know it: its ASIN, when Audible has one, and each title it goes by.
struct SirenReadKey: Codable, Equatable {
  struct Title: Codable, Equatable {
    let title: String
    /// Every author's name, and the first one's surname: lists write initials and co-authors their
    /// own way.
    let authors: String
    let surname: String

    init(_ title: String, author: String) {
      self.title = SirenText.matchKey(title)
      authors = SirenText.matchKey(author)
      surname =
        SirenText.matchKey(author.components(separatedBy: ",").first ?? author)
        .split(separator: " ").last.map(String.init) ?? ""
    }

    func matches(_ other: Self) -> Bool {
      guard title == other.title, !title.isEmpty else { return false }
      return authors.split(separator: " ").contains { $0 == other.surname }
        || other.authors.split(separator: " ").contains { $0 == surname }
    }
  }

  var asin: String?
  var titles: [Title]

  /// The same recording, or another one of the same book.
  func matches(_ other: Self) -> Bool {
    if let asin, asin == other.asin { return true }
    return titles.contains { title in other.titles.contains(where: title.matches) }
  }
}

/// Books you marked as already read: ones read in print or in another app, that Audiobookshelf
/// doesn't know about. Each Audiobookshelf user has their own list, in iCloud key-value storage, so
/// it follows them to every device. Nothing is sent to Audiobookshelf.
@MainActor @Observable
final class SirenReadMarks {
  static let shared = SirenReadMarks()

  private struct Mark: Codable, Equatable {
    let id: UUID
    let key: SirenReadKey
    /// False once undone. It's kept a while, so a device that still has the mark doesn't bring it back.
    var isRead: Bool
    var changedAt: Date
  }

  private static let undoneKeepFor: TimeInterval = 90 * 24 * 3600

  /// By Audiobookshelf user ID, which is the same on every device; a connection's ID isn't.
  private var marks: [String: [Mark]] = [:]
  /// Each connection's user ID, once the server has said.
  private var users: [String: String] = [:]
  @ObservationIgnored private let store = NSUbiquitousKeyValueStore.default

  private init() {
    NotificationCenter.default.addObserver(
      forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
      object: store,
      queue: .main
    ) { notification in
      // Another device's marks merge with this one's; a different iCloud account replaces them.
      let reason = notification.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
      let isAccountChange = reason == NSUbiquitousKeyValueStoreAccountChange
      MainActor.assumeIsolated { SirenReadMarks.shared.storeChanged(isAccountChange: isAccountChange) }
    }
    store.synchronize()
  }

  /// Gets this profile's marks ready. Until then nothing shows as read.
  func load() async {
    _ = try? await currentUser()
  }

  func isRead(_ key: SirenReadKey) -> Bool {
    guard let connection = Self.connection, let user = users[connection] else { return false }
    return marks[user]?.contains { $0.isRead && $0.key.matches(key) } ?? false
  }

  /// The book with its cover in full color if you marked it as read.
  func applied(to book: SirenBook) -> SirenBook {
    guard isRead(book.readKey) else { return book }
    var book = book
    book.progress = 1
    return book
  }

  func set(_ isRead: Bool, _ key: SirenReadKey) async throws {
    let user = try await currentUser()
    var list = Self.merge(marks[user] ?? [], stored(user))
    if isRead {
      guard !list.contains(where: { $0.isRead && $0.key.matches(key) }) else { return }
      list.append(Mark(id: UUID(), key: key, isRead: true, changedAt: .now))
    } else {
      for index in list.indices where list[index].isRead && list[index].key.matches(key) {
        list[index].isRead = false
        // Later than the mark even if another device's clock is ahead.
        list[index].changedAt = max(.now, list[index].changedAt.addingTimeInterval(1))
      }
    }
    marks[user] = list
    write(list, for: user)
  }

  // MARK: Whose marks

  /// The signed-in connection, by name too: signing in again can change who it is.
  private static var connection: String? {
    Audiobookshelf.shared.authentication.server.map { "\($0.id)/\($0.username ?? "")" }
  }

  nonisolated private struct Me: Decodable, Sendable {
    let id: String
  }

  private func currentUser() async throws -> String {
    guard let connection = Self.connection else { throw URLError(.userAuthenticationRequired) }
    if let user = users[connection] { return user }
    let me: Me = try await Audiobookshelf.shared.send("/api/me")
    // Someone switched profiles meanwhile.
    guard Self.connection == connection else { throw CancellationError() }
    if marks[me.id] == nil { marks[me.id] = stored(me.id) }
    users[connection] = me.id
    return me.id
  }

  // MARK: iCloud

  private static func storeKey(_ user: String) -> String { "siren.read.\(user)" }

  private func stored(_ user: String) -> [Mark] {
    store.data(forKey: Self.storeKey(user)).flatMap { try? JSONDecoder().decode([Mark].self, from: $0) } ?? []
  }

  private func write(_ list: [Mark], for user: String) {
    guard let data = try? JSONEncoder().encode(list) else { return }
    store.set(data, forKey: Self.storeKey(user))
    store.synchronize()
  }

  private func storeChanged(isAccountChange: Bool) {
    for (user, known) in marks {
      let stored = stored(user)
      let list = isAccountChange ? stored : Self.merge(known, stored)
      marks[user] = list
      if list != stored { write(list, for: user) }
    }
  }

  /// Every mark either list has, the later change of one both have, in the same order on every device.
  private static func merge(_ first: [Mark], _ second: [Mark]) -> [Mark] {
    let cutoff = Date.now.addingTimeInterval(-undoneKeepFor)
    return Dictionary((first + second).map { ($0.id, $0) }) { $0.changedAt >= $1.changedAt ? $0 : $1 }
      .values
      .filter { $0.isRead || $0.changedAt > cutoff }
      .sorted { ($0.changedAt, $0.id.uuidString) < ($1.changedAt, $1.id.uuidString) }
  }
}

extension SirenBook {
  var readKey: SirenReadKey {
    SirenReadKey(asin: asin, titles: [.init(title, author: author)])
  }
}

extension View {
  /// Press and hold a book you don't have to mark it as already read, or to undo that. `canMark` is
  /// off for books in the library, which have Mark as Finished on their page.
  func sirenReadMenu(_ key: SirenReadKey, canMark: Bool = true) -> some View {
    contextMenu { SirenReadMenuItems(key: key, canMark: canMark) }
  }

  /// The same for a card on a shelf. While held it gets a background, so its title doesn't run into
  /// the shelf behind it.
  func sirenReadCardMenu(_ key: SirenReadKey, canMark: Bool = true) -> some View {
    contextMenu {
      SirenReadMenuItems(key: key, canMark: canMark)
    } preview: {
      padding(14).background(SirenTheme.raised)
    }
  }
}

private struct SirenReadMenuItems: View {
  let key: SirenReadKey
  let canMark: Bool
  @State private var marks = SirenReadMarks.shared

  var body: some View {
    let isRead = marks.isRead(key)
    if isRead || canMark {
      Button(
        isRead ? "Mark as Not Read" : "Already Read",
        systemImage: isRead ? "arrow.uturn.backward" : "checkmark.circle"
      ) {
        Task {
          do {
            try await marks.set(!isRead, key)
          } catch {
            Toast(error: error.localizedDescription).show()
          }
        }
      }
    }
  }
}
