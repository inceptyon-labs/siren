import API
import Combine
import Foundation
import OSLog
import WatchConnectivity

final class WatchConnectivityManager: NSObject, ObservableObject {
  static let shared = WatchConnectivityManager()

  @Published var continueListeningBooks: [WatchBook] = []
  @Published var hasCurrentBook: Bool = false
  @Published var playbackRate: Float = 1.0
  @Published var homeSections: [WatchHomeSection] = []

  let positions = WatchPositionStore.shared
  let complication = WatchComplicationUpdater()
  let backgroundTasks = WatchBackgroundTasks()

  var connectionData: Data?

  var customHeaders: [String: String] {
    Audiobookshelf.shared.authentication.server?.customHeaders ?? [:]
  }

  var skipForwardInterval: Double {
    get {
      let value = UserDefaults.standard.double(forKey: Keys.skipForwardInterval)
      return value > 0 ? value : 30
    }
    set {
      UserDefaults.standard.set(newValue, forKey: Keys.skipForwardInterval)
    }
  }

  var skipBackwardInterval: Double {
    get {
      let value = UserDefaults.standard.double(forKey: Keys.skipBackwardInterval)
      return value > 0 ? value : 30
    }
    set {
      UserDefaults.standard.set(newValue, forKey: Keys.skipBackwardInterval)
    }
  }

  private(set) var session: WCSession?
  private var cancellables = Set<AnyCancellable>()

  private enum Keys {
    static let continueListeningBooks = "continue_listening_books"
    static let skipForwardInterval = "skip_forward_interval"
    static let skipBackwardInterval = "skip_backward_interval"
  }

  var isReachable: Bool {
    session?.isReachable ?? false
  }

  private override init() {
    super.init()

    loadPersistedBooks()
    setupObservers()

    if WCSession.isSupported() {
      session = WCSession.default
      session?.delegate = self
      backgroundTasks.observe(WCSession.default)
      session?.activate()
    }
  }

  private func setupObservers() {
    LocalBookStorage.shared.$books
      .dropFirst()
      .map { books in
        DownloadStatus(
          downloaded: books.filter { $0.isDownloaded }.map { $0.id },
          queued: books.filter { !$0.isDownloaded }.map { $0.id }
        )
      }
      .removeDuplicates()
      .receive(on: DispatchQueue.main)
      .sink { [weak self] status in
        self?.sendDownloadStatus(status)
      }
      .store(in: &cancellables)
  }

  private func loadPersistedBooks() {
    if let data = UserDefaults.standard.data(forKey: Keys.continueListeningBooks),
      let books = try? JSONDecoder().decode([WatchBook].self, from: data)
    {
      continueListeningBooks = books
      AppLogger.watchConnectivity.info("Loaded \(books.count) persisted books")
    }
  }

  func persistBooks(_ books: [WatchBook]) {
    guard let data = try? JSONEncoder().encode(books) else { return }
    UserDefaults.standard.set(data, forKey: Keys.continueListeningBooks)
    positions.persistProgress()
  }

  func updateComplication() {
    complication.update(next: continueListeningBooks.first, playbackRate: playbackRate)
  }
}

extension WatchConnectivityManager: WCSessionDelegate {
  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    if let error {
      AppLogger.watchConnectivity.error("Watch session activation failed: \(error)")
    } else {
      AppLogger.watchConnectivity.info(
        "Watch session activated with state: \(activationState.rawValue)"
      )

      if activationState == .activated {
        let context = session.receivedApplicationContext
        Task { @MainActor in
          handleContext(context)
          flushLocalSessions()
          sendDownloadStatus()
          backgroundTasks.completeIfNeeded()
        }
      }
    }
  }

  func sessionReachabilityDidChange(_ session: WCSession) {
    guard session.isReachable else { return }
    Task { @MainActor in
      flushLocalSessions()
      DownloadManager.shared.resumeIncompleteDownloads(bypassThrottle: true)
    }
  }

  func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
    Task { @MainActor in
      handleContext(applicationContext)
      backgroundTasks.completeIfNeeded()
    }
  }

  func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
    Task { @MainActor in
      switch userInfo["command"] as? String {
      case "downloadBook":
        handleDownloadRequest(userInfo)
      case "complication":
        handleComplicationUpdate(userInfo)
      default:
        break
      }
      backgroundTasks.completeIfNeeded()
    }
  }

  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    Task { @MainActor in
      handleMessage(message)
    }
  }

  private func handleMessage(_ message: [String: Any]) {
    if message["command"] as? String == "downloadBook" {
      handleDownloadRequest(message)
    }
  }
}
