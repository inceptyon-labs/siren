import API
import Combine
import Foundation

/// Where each sign-in is in its books, and which of them is active.
final class WatchPositionStore: ObservableObject {
  static let shared = WatchPositionStore()

  @Published private(set) var progress: [String: Double] = [:]
  private var progressUpdatedAt: [String: Double] = [:]
  // SIREN: `progress` belongs to this sign-in, the last one the iPhone made active. The others'
  // positions wait in `otherPositions` until theirs is active again.
  @Published private(set) var signInID: String?
  private var otherPositions: [String: WatchPositions] = [:]
  private var signInAddresses: [String: [String]] = [:]

  private enum Keys {
    static let progress = "progress"
    static let progressUpdatedAt = "progress_updated_at"
    static let signInID = "sign_in_id"  // SIREN
    static let otherPositions = "other_positions"  // SIREN
    static let signInAddresses = "sign_in_addresses"  // SIREN
  }

  private init() {
    if let progressData = UserDefaults.standard.dictionary(forKey: Keys.progress)
      as? [String: Double]
    {
      progress = progressData
    }

    if let updatedAtData = UserDefaults.standard.dictionary(forKey: Keys.progressUpdatedAt)
      as? [String: Double]
    {
      progressUpdatedAt = updatedAtData
    }

    // SIREN
    signInID =
      UserDefaults.standard.string(forKey: Keys.signInID) ?? Audiobookshelf.shared.authentication.server?.id
    signInAddresses =
      UserDefaults.standard.dictionary(forKey: Keys.signInAddresses) as? [String: [String]] ?? [:]
    if let data = UserDefaults.standard.data(forKey: Keys.otherPositions),
      let positions = try? JSONDecoder().decode([String: WatchPositions].self, from: data)
    {
      otherPositions = positions
    }
    rememberAddresses()
  }

  /// The sign-in that playing this book on the Watch counts for.
  func listener(of book: WatchBook) -> String? {
    WatchListening.listener(active: signInID, downloadedBy: book.serverID, addresses: signInAddresses)
  }

  func position(of bookID: String, for serverID: String?) -> Double? {
    guard let serverID, serverID != signInID else { return progress[bookID] }
    return otherPositions[serverID]?.times[bookID]
  }

  // SIREN: a book that was playing when the profile changed goes on for the profile it started with
  func recordLocalProgress(bookID: String, currentTime: Double, serverID: String?) {
    let serverID = serverID ?? signInID
    let updatedAt = Date().timeIntervalSince1970
    if let serverID, serverID != signInID {
      otherPositions[serverID, default: WatchPositions()].times[bookID] = currentTime
      otherPositions[serverID, default: WatchPositions()].updatedAt[bookID] = updatedAt
      persistOtherPositions()
    } else {
      progress[bookID] = currentTime
      progressUpdatedAt[bookID] = updatedAt
      persistProgress()
    }

    if let book = LocalBookStorage.shared.books.first(where: { $0.id == bookID }), listener(of: book) == serverID {
      LocalBookStorage.shared.updateProgress(for: bookID, currentTime: currentTime)
    }
  }

  /// Takes the iPhone's position in a book, unless the Watch's own is newer.
  func accept(_ currentTime: Double, updatedAt: Double?, for bookID: String) -> Bool {
    guard let remoteUpdatedAt = updatedAt,
      remoteUpdatedAt > progressUpdatedAt[bookID] ?? 0
    else { return false }

    progressUpdatedAt[bookID] = remoteUpdatedAt
    progress[bookID] = currentTime
    return true
  }

  /// Puts away the positions of the sign-in that was active and brings back this one's.
  /// - Returns: whether another sign-in was active before.
  func switchSignIn(to serverID: String) -> Bool {
    let previous = signInID
    signInID = serverID
    UserDefaults.standard.set(serverID, forKey: Keys.signInID)
    guard let previous, previous != serverID else { return false }

    let positions = otherPositions.exchange(
      WatchPositions(times: progress, updatedAt: progressUpdatedAt),
      of: previous,
      for: serverID
    )
    progressUpdatedAt = positions.updatedAt
    progress = positions.times
    persistOtherPositions()
    persistProgress()

    let books = LocalBookStorage.shared.books.map { book in
      var book = book
      book.serverID = book.serverID ?? previous
      book.currentTime = position(of: book.id, for: listener(of: book)) ?? 0
      return book
    }
    if !books.isEmpty {
      LocalBookStorage.shared.saveBooks(books)
    }
    return true
  }

  func rememberAddresses() {
    guard let server = Audiobookshelf.shared.authentication.server else { return }
    signInAddresses[server.id] = [server.baseURL, server.alternativeURL].compactMap { url in
      url?.host().map { "\($0.lowercased()):\(url?.port ?? 0)" }
    }
    UserDefaults.standard.set(signInAddresses, forKey: Keys.signInAddresses)
  }

  private func persistOtherPositions() {
    guard let data = try? JSONEncoder().encode(otherPositions) else { return }
    UserDefaults.standard.set(data, forKey: Keys.otherPositions)
  }

  func persistProgress() {
    UserDefaults.standard.set(progress, forKey: Keys.progress)
    UserDefaults.standard.set(progressUpdatedAt, forKey: Keys.progressUpdatedAt)
  }
}
