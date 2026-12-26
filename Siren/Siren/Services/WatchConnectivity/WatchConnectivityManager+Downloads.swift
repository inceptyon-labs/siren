import Foundation
import Logging
import WatchConnectivity

/// Asks the Watch to download books, and renews the links of those it still has queued.
extension WatchConnectivityManager {
  func requestWatchDownload(bookID: String, podcastID: String? = nil) {
    watchEpisodePodcastIDs[bookID] = podcastID
    Task {
      await sendDownloadRequest(bookID: bookID, refreshOnly: false)
    }
  }

  func refreshQueuedWatchDownloads() {
    let queuedBookIDs = watchQueuedBookIDs
    guard !queuedBookIDs.isEmpty, canDownloadToWatch else { return }

    if let lastQueuedDownloadsRefresh, Date().timeIntervalSince(lastQueuedDownloadsRefresh) < 60 {
      return
    }
    lastQueuedDownloadsRefresh = Date()

    Task {
      for bookID in queuedBookIDs {
        await sendDownloadRequest(bookID: bookID, refreshOnly: true)
      }
    }
  }

  private func sendDownloadRequest(bookID: String, refreshOnly: Bool) async {
    guard let session, canDownloadToWatch else { return }

    let payload: [String: Any]
    do {
      payload = try await WatchSessionPayload.make(
        bookID: bookID,
        podcastID: watchEpisodePodcastIDs[bookID],
        forDownload: true
      )
    } catch {
      AppLogger.watchConnectivity.error("Failed to prepare watch download for \(bookID): \(error)")
      return
    }

    for transfer in session.outstandingUserInfoTransfers
    where transfer.userInfo["command"] as? String == "downloadBook"
      && (transfer.userInfo["book"] as? [String: Any])?["id"] as? String == bookID
    {
      transfer.cancel()
    }

    let message: [String: Any] = [
      "command": "downloadBook",
      "book": payload,
      "sentAt": Date().timeIntervalSince1970,
      "refreshOnly": refreshOnly,
    ]

    session.transferUserInfo(message)

    if session.isReachable {
      session.sendMessage(message, replyHandler: nil) { error in
        AppLogger.watchConnectivity.error("Failed to send download request to watch: \(error)")
      }
    }

    AppLogger.watchConnectivity.info("Sent download request for \(bookID) to watch, refreshOnly=\(refreshOnly)")
  }
}
