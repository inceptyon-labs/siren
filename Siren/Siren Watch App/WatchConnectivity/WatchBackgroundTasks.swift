import Foundation
import WatchConnectivity
import WatchKit

/// Keeps the app running in the background until what the iPhone sent has arrived and its downloads have started.
final class WatchBackgroundTasks {
  /// Download requests from the iPhone whose downloads haven't started yet.
  var pendingDownloadRequests = 0

  private var session: WCSession?
  private var backgroundTasks: [WKWatchConnectivityRefreshBackgroundTask] = []
  private var sessionObservations: [NSKeyValueObservation] = []

  func handle(_ task: WKWatchConnectivityRefreshBackgroundTask) {
    backgroundTasks.append(task)
    completeIfNeeded()

    Task { [weak self] in
      try? await Task.sleep(for: .seconds(10))
      guard let self, let index = backgroundTasks.firstIndex(where: { $0 === task }) else { return }
      backgroundTasks.remove(at: index)
      task.setTaskCompletedWithSnapshot(false)
    }
  }

  func observe(_ session: WCSession) {
    self.session = session

    let onChange: () -> Void = { [weak self] in
      Task { @MainActor in
        self?.completeIfNeeded()
      }
    }

    sessionObservations = [
      session.observe(\.hasContentPending) { _, _ in onChange() },
      session.observe(\.activationState) { _, _ in onChange() },
    ]
  }

  func completeIfNeeded() {
    guard !backgroundTasks.isEmpty,
      let session,
      session.activationState == .activated,
      !session.hasContentPending,
      pendingDownloadRequests == 0
    else { return }

    for task in backgroundTasks {
      task.setTaskCompletedWithSnapshot(false)
    }
    backgroundTasks.removeAll()
  }
}
