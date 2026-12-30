import Foundation
import Logging
import Models
import ReadiumNavigator
import ReadiumShared
import UIKit

extension EbookReaderViewModel {
  enum EbookError: Error {
    case unsupportedFormat
  }

  /// Stops when the reader closes meanwhile. After `onDisappear`, nothing would undo what it sets.
  func loadEbook() async {
    do {
      isLoading = true
      error = nil

      let localURL = try await localFileURL()

      let publication = try await publicationLoader.open(at: localURL)
      try Task.checkCancellation()
      NarrationProgressSync.openReaderBookID = bookID

      self.publication = publication
      self.supportsSettings = publication.conforms(to: .epub)
      self.supportsSearch = publication.isSearchable
      self.publicationIndex = PublicationIndex(
        publication: publication,
        positions: (try? await publication.positions().get()) ?? []
      )

      let initialLocation = await savedLocation(in: publication)
      try Task.checkCancellation()

      let navigator = try createNavigator(
        for: publication,
        initialLocation: initialLocation
      )
      show(navigator, for: publication)

      updateProgress()
      updateCurrentChapterIndex()
      setupMediaOverlay(for: publication)
      supportsReadAlong = isReadAlongSupported
      refreshCatchUpOffer()

      await setupChapters()
      (chapterProgress as? ChapterProgressViewModel)?.chapters = chapters

      await (cover as? EbookCoverViewModel)?.load(publication)
      try Task.checkCancellation()

      isLoading = false
      updateAutoScroll()
    } catch {
      guard !Task.isCancelled else { return }
      AppLogger.viewModel.error("Failed to load ebook: \(error)")
      self.error = "Failed to load ebook. Please try again."
      cover = nil
      isLoading = false
    }
  }

  /// The book's file on the device, after downloading it when needed.
  private func localFileURL() async throws -> URL {
    switch source {
    case .local(let url, let bookID):
      NarrationImporter.shared.importIfNeeded(bookID: bookID)
      return url

    case .book(let book):
      return try await fileDownloader.downloadEbook(book)

    case .temporary(let remoteURL):
      return try await fileDownloader.downloadTemporaryFile(from: remoteURL)
    }
  }

  private func savedLocation(in publication: Publication) async -> Locator? {
    guard let bookID else { return nil }

    let mediaProgress = try? MediaProgress.fetch(bookID: bookID)

    if let locationString = mediaProgress?.ebookLocation,
      let locator = try? Locator(jsonString: locationString)
    {
      AppLogger.viewModel.info("Restored from ebookLocation")
      return locator
    }

    let ebookProgress = mediaProgress?.ebookProgress.flatMap { $0 > 0 ? $0 : nil }
    // Not read yet: start where the audiobook is, or at the beginning once it's finished.
    let audioProgress = mediaProgress?.isFinished == true ? 0 : MediaProgress.progress(for: bookID)
    let progress = ebookProgress ?? audioProgress
    let location = await publication.locate(progression: progress)
    AppLogger.viewModel.info("Restored from ebookProgress: \(progress)")
    return location
  }

  private func show(_ navigator: any Navigator, for publication: Publication) {
    self.navigator = navigator
    self.readerViewController = navigator as? UIViewController

    if navigator is EPUBNavigatorViewController {
      backgroundColor = themeBackgroundColor
      textColor = themeTextColor
    }

    if publication.conforms(to: .epub), publication.metadata.layout != .fixed,
      let epubNavigator = navigator as? EPUBNavigatorViewController
    {
      chapterProgress = ChapterProgressViewModel(
        navigator: epubNavigator,
        publication: publication,
        publicationIndex: publicationIndex,
        preferences: preferences
      )
    }
    updateProgressHeaderInset()
    updateMiniPlayerInset()
  }

  private func createNavigator(
    for publication: Publication,
    initialLocation: Locator?
  ) throws -> any Navigator {
    if publication.conforms(to: .epub) || publication.conforms(to: .divina) {
      let navigator = try EPUBNavigatorViewController(
        publication: publication,
        initialLocation: initialLocation,
        config: EPUBNavigatorViewController.Configuration(
          preferences: epubPreferences(for: publication),
          editingActions: editingActions,
          contentInset: [
            .compact: (top: 40, bottom: 0),
            .regular: (top: 40, bottom: 0),
          ],
          decorationTemplates: HTMLDecorationTemplate.defaultTemplates(experimentalPositioning: true)
        )
      )
      navigator.delegate = self
      return navigator
    } else if publication.conforms(to: .pdf) {
      let navigator = try PDFNavigatorViewController(
        publication: publication,
        initialLocation: initialLocation,
        config: .init()
      )
      navigator.delegate = self
      return navigator
    } else {
      throw EbookError.unsupportedFormat
    }
  }
}
