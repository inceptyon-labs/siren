import Foundation
import OSLog
import WatchConnectivity

/// Downloads what the iPhone asks for, and tells it what's downloaded and what's queued.
extension WatchConnectivityManager {
  func sendDownloadStatus(_ status: DownloadStatus = .current) {
    guard let session, session.activationState == .activated else { return }

    for transfer in session.outstandingUserInfoTransfers
    where transfer.userInfo["command"] as? String == "syncDownloadedBooks" {
      transfer.cancel()
    }

    session.transferUserInfo([
      "command": "syncDownloadedBooks",
      "bookIDs": status.downloaded,
      "queuedBookIDs": status.queued,
    ])

    AppLogger.watchConnectivity.info(
      "Sent \(status.downloaded.count) downloaded and \(status.queued.count) queued book IDs to iPhone"
    )
  }

  func handleDownloadRequest(_ userInfo: [String: Any]) {
    guard let payload = userInfo["book"] as? [String: Any], let book = makeBook(from: payload) else {
      AppLogger.watchConnectivity.error("Received invalid download request from iPhone")
      return
    }

    let sentAt = (userInfo["sentAt"] as? Double).map { Date(timeIntervalSince1970: $0) }
    let refreshOnly = userInfo["refreshOnly"] as? Bool ?? false

    AppLogger.watchConnectivity.info("Received download request for \(book.id), refreshOnly=\(refreshOnly)")

    backgroundTasks.pendingDownloadRequests += 1
    DownloadManager.shared.startDownload(
      for: book,
      downloadTracks: book.tracks,
      payloadSentAt: sentAt,
      refreshOnly: refreshOnly,
      onArmed: { [weak self] in
        guard let self else { return }
        backgroundTasks.pendingDownloadRequests -= 1
        backgroundTasks.completeIfNeeded()
      }
    )

    if !refreshOnly {
      sendDownloadStatus()
    }
  }
}
