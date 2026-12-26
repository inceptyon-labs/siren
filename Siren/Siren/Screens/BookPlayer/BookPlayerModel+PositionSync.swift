import Foundation
import Logging
import Models
import UIKit

extension BookPlayerModel {
  private static let secondsOfListeningBeforeDismissing: TimeInterval = 30

  func refreshPositionSyncOffer() {
    guard #available(iOS 26.0, *) else { return }

    guard positionSyncMessage == nil, positionSyncCheck == nil,
      UIApplication.shared.applicationState == .active
    else {
      return
    }

    guard playerManager.reader?.readAlong?.status.isActive != true else {
      AppLogger.readAlong.info("Catch Up: Read Along is running, leaving the narration session alone")
      return
    }

    guard let context = pendingPositionSyncOffer() else { return }

    positionSyncCheck = Task { [weak self] in
      defer { self?.positionSyncCheck = nil }
      await self?.verifyPositionSyncOffer(context)
    }
  }

  func dismissPositionSyncIfListeningOn(at time: TimeInterval) {
    guard positionSyncMessage != nil, let shown = positionSyncShownAt else { return }
    guard time - shown >= Self.secondsOfListeningBeforeDismissing else { return }

    positionSyncMessage = nil
    positionSyncShownAt = nil

    guard let ebookProgress = mediaProgress.ebookProgress else { return }
    PositionSyncOffer.dismiss(.toAudiobook, bookID: id, at: ebookProgress)
    AppLogger.readAlong.info("Catch Up: dismissed, you kept listening from here")
  }

  private func pendingPositionSyncOffer() -> BookSyncContext? {
    guard UserPreferences.shared.positionSyncOffers,
      (try? LocalBook.fetch(bookID: id))?.hasImportedNarration != true
    else {
      return nil
    }

    guard let ebookProgress = mediaProgress.ebookProgress else {
      AppLogger.readAlong.info("Catch Up: no ebook progress recorded for \(self.id)")
      return nil
    }

    let ebook: String = String(format: "%.4f", ebookProgress)
    let audio: String = String(format: "%.4f", mediaProgress.progress)
    let written: String = "\(mediaProgress.lastUpdate)"
    AppLogger.readAlong.info(
      "Catch Up: ebook \(ebook), audio \(audio) at \(Int(self.mediaProgress.currentTime))s, written \(written)"
    )

    guard
      PositionSyncOffer.needsCheck(
        .toAudiobook,
        bookID: id,
        audioTime: mediaProgress.currentTime,
        ebookProgress: ebookProgress
      )
    else {
      AppLogger.readAlong.info("Catch Up: neither position has moved since the last check")
      return nil
    }

    if let dismissal = PositionSyncOffer.dismissal(
      .toAudiobook,
      bookID: id,
      at: ebookProgress,
      duration: mediaProgress.duration
    ) {
      AppLogger.readAlong.info(
        "Catch Up: suppressed, already synced or dismissed for scope '\(dismissal.rawValue)'"
      )
      return nil
    }

    guard let localBook = try? LocalBook.fetch(bookID: id) else { return nil }
    let context = BookSyncContext(localBook: localBook)

    guard context.hasEbook else {
      AppLogger.readAlong.info("Catch Up: the ebook is not downloaded")
      return nil
    }

    guard context.isDownloaded else {
      AppLogger.readAlong.info("Catch Up: the audiobook is not fully downloaded")
      return nil
    }

    return context
  }

  @available(iOS 26.0, *)
  private func verifyPositionSyncOffer(_ context: BookSyncContext) async {
    let alignment = await PositionSyncCheck.measure(
      context: context,
      audioTime: mediaProgress.currentTime
    )
    guard !Task.isCancelled else { return }

    if let ebookProgress = mediaProgress.ebookProgress {
      PositionSyncOffer.recordCheck(
        .toAudiobook,
        bookID: id,
        audioTime: mediaProgress.currentTime,
        ebookProgress: ebookProgress
      )
    }

    guard let alignment else {
      AppLogger.readAlong.info("Catch Up: the narration could not be placed in the ebook")
      return
    }

    guard alignment.isEbookAhead else {
      AppLogger.readAlong.info("Catch Up: the audiobook is already where you stopped reading")
      return
    }

    let ahead: String = Duration.seconds(alignment.seconds(over: context.duration))
      .formatted(.units(allowed: [.hours, .minutes], width: .wide))
    positionSyncMessage = "You've read about \(ahead) further than you've listened."
    positionSyncShownAt = mediaProgress.currentTime
  }
}
