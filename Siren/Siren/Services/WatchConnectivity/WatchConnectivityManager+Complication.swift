import Foundation
import WatchConnectivity

/// Sends the watch face what's playing, when what it shows would otherwise be wrong.
extension WatchConnectivityManager {
  func needsComplicationRefresh(currentTime: Double) -> Bool {
    guard let lastComplicationTransfer else { return true }

    let elapsed = Date().timeIntervalSince(lastComplicationTransfer.savedAt)
    let expectedTime = lastComplicationTransfer.currentTime + elapsed * Double(lastComplicationTransfer.rate)
    return elapsed > 30 * 60 || abs(currentTime - expectedTime) > 60
  }

  func scheduleRateTransfer() {
    rateTransferTask?.cancel()
    rateTransferTask = Task {
      try? await Task.sleep(for: .seconds(2))
      guard !Task.isCancelled else { return }
      transferComplicationUpdate()
    }
  }

  func transferComplicationUpdate() {
    rateTransferTask?.cancel()

    guard let session, session.activationState == .activated, session.isComplicationEnabled else { return }

    var userInfo: [String: Any] = ["command": "complication"]
    userInfo["nowPlaying"] = context["nowPlaying"]
    userInfo["currentBook"] = context["currentBook"]
    userInfo["playbackRate"] = context["playbackRate"]
    userInfo["progress"] = context["progress"]
    userInfo["progressUpdatedAt"] = context["progressUpdatedAt"]
    userInfo["serverID"] = contextServerID  // SIREN
    session.transferCurrentComplicationUserInfo(userInfo)

    if let nowPlaying = context["nowPlaying"] as? [String: Any],
      let savedAt = nowPlaying["savedAt"] as? Double,
      let currentTime = nowPlaying["currentTime"] as? Double
    {
      lastComplicationTransfer = (
        savedAt: Date(timeIntervalSince1970: savedAt),
        currentTime: currentTime,
        rate: context["playbackRate"] as? Float ?? 1
      )
    }
  }
}
