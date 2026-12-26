import Foundation
import Testing

@testable import Models

/// Part of the progress suite, so it never switches databases while one of those tests runs.
extension MediaProgressSyncTests {
  @Test(.timeLimit(.minutes(1))) func observingFindsTheRowAndSeesLaterChanges() async throws {
    try MediaProgress.updateProgress(for: "other", currentTime: 10, duration: 600, progress: 0.1)
    try MediaProgress.updateProgress(for: "book", currentTime: 60, duration: 600, progress: 0.1)

    var seen: [TimeInterval?] = []
    for await row in MediaProgress.observe(bookID: "book") {
      seen.append(row?.currentTime)
      guard seen.count == 1 else { break }
      try MediaProgress.updateProgress(for: "other", currentTime: 20, duration: 600, progress: 0.1)
      try MediaProgress.updateProgress(for: "book", currentTime: 300, duration: 600, progress: 0.5)
    }

    #expect(seen == [60, 300])
  }

  @Test(.timeLimit(.minutes(1))) func observingSeesARowInsertedAfterwards() async throws {
    let rows = MediaProgress.observe(bookID: "book")
    // The observation is ahead of this on the main actor, so it finds no row and waits for one.
    let inserts = Task {
      try MediaProgress(bookID: "other", currentTime: 10, duration: 600).save()
      try MediaProgress(bookID: "book", currentTime: 60, duration: 600).save()
    }

    for await row in rows {
      #expect(row?.bookID == "book")
      #expect(row?.currentTime == 60)
      break
    }
    try await inserts.value
  }
}
