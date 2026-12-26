import Foundation
import OSLog
import WatchConnectivity

/// Starts sessions through the iPhone, or with the server when the iPhone can't be reached.
extension WatchConnectivityManager {
  // SIREN: with `serverID`, only a session of that sign-in is started
  func startSession(for book: WatchBook, forDownload: Bool = false, serverID: String? = nil) async -> WatchBook? {
    guard isReachable else {
      return await WatchDirectSession.start(for: book, forDownload: forDownload, serverID: serverID)
    }

    return await withCheckedContinuation { continuation in
      startSessionWithCallback(for: book, forDownload: forDownload, serverID: serverID) { book in
        continuation.resume(returning: book)
      }
    }
  }

  private func startSessionWithCallback(
    for book: WatchBook,
    forDownload: Bool,
    serverID: String?,
    completion: @escaping (WatchBook?) -> Void
  ) {
    AppLogger.watchConnectivity.info(
      "startSession called for \(book.id), forDownload=\(forDownload)"
    )

    guard let session = session else {
      AppLogger.watchConnectivity.error("Cannot start session - no WCSession instance")
      completion(nil)
      return
    }

    AppLogger.watchConnectivity.info(
      "Session state - isReachable: \(session.isReachable), activationState: \(session.activationState.rawValue)"
    )

    guard session.isReachable else {
      AppLogger.watchConnectivity.error("Cannot start session - session not reachable")
      completion(nil)
      return
    }

    AppLogger.watchConnectivity.info("Sending startSession message to iOS...")

    var message: [String: Any] = [
      "command": "startSession",
      "bookID": book.id,
      "forDownload": forDownload,
    ]
    message["podcastID"] = book.podcastID
    message["serverID"] = serverID  // SIREN

    session.sendMessage(
      message,
      replyHandler: { response in
        AppLogger.watchConnectivity.info("Received reply from iOS")

        guard let book = self.makeBook(from: response) else {
          if let error = response["error"] as? String {
            AppLogger.watchConnectivity.error("Failed to start session: \(error)")
          }
          completion(nil)
          return
        }

        AppLogger.watchConnectivity.info("Started session for \(book.id)")
        completion(book)
      },
      errorHandler: { error in
        AppLogger.watchConnectivity.error("sendMessage error: \(error.localizedDescription)")
        completion(nil)
      }
    )
  }

  func makeBook(from response: [String: Any]) -> WatchBook? {
    guard var book = WatchBook(session: response) else { return nil }
    book.currentTime = positions.position(of: book.id, for: book.serverID) ?? book.currentTime  // SIREN
    return book
  }
}
