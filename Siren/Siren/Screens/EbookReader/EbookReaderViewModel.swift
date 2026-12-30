import API
import Combine
import Foundation
import Logging
import Models
import ReadiumNavigator
import ReadiumShared
import SwiftUI
import UIKit

final class EbookReaderViewModel: EbookReaderView.Model {
  enum Source {
    case local(url: URL, bookID: String)
    case book(Book)
    case temporary(URL)
  }

  let source: Source
  var bookID: String? {
    switch source {
    case .local(_, let bookID): return bookID
    case .book(let book): return book.id
    case .temporary: return nil
    }
  }
  var publication: Publication?
  var navigator: (any Navigator)?
  var lastProgressUpdate: Date?
  var hasUnsyncedProgress = false
  private var progressSync: Task<Void, Never>?
  let audiobookshelf = Audiobookshelf.shared
  var publicationIndex = PublicationIndex()
  var positions: [Locator] { publicationIndex.positions }

  var pendingReadAlongDecorations: [Decoration]?
  var lastReadAlongDecorationAt: Date?
  var lastLeadingDecorationKey: String?
  var lastDecorationAuditAt: Date?
  var readAlongDecorationTask: Task<Void, Never>?

  var pendingReadAlongNavigation: Locator?
  var readAlongNavigationTask: Task<Void, Never>?
  var readerSuspendedAt: Date?
  var mediaOverlayLoad: Task<Void, Never>?
  var mediaOverlayTimeline: MediaOverlayTimeline?
  var mediaOverlayClipIndex: Int?
  var mediaOverlayFollowTask: Task<Void, Never>?
  var mediaOverlayRetargetTask: Task<Void, Never>?
  var hasPositionedReader = false

  var catchUpCheck: Task<Void, Never>?
  private var cancellables = Set<AnyCancellable>()
  private var restoreLocationTask: Task<Void, Never>?
  private var loadTask: Task<Void, Never>?
  private var locationBeforeResize: Locator?

  let publicationLoader = EbookPublicationLoader()
  let fileDownloader = EbookFileDownloader()
  let autoScroller = EbookAutoScroller()

  init(source: Source) {
    self.source = source
    super.init()
    hasAudiobook =
      switch source {
      case .local(_, let bookID): (try? LocalBook.fetch(bookID: bookID))?.mediaType.contains(.audiobook) == true
      case .book(let book): book.mediaType.contains(.audiobook)
      case .temporary: false
      }
    cover = EbookCoverViewModel(preferences: preferences)
    observeChanges()
  }

  func observeChanges() {
    preferences.objectWillChange
      .sink { [weak self] _ in
        self?.objectWillChange.send()
      }
      .store(in: &cancellables)

    preferences.objectWillChange
      .debounce(for: .milliseconds(100), scheduler: RunLoop.main)
      .sink { [weak self] _ in
        guard let self else { return }
        self.applyPreferences(self.preferences)
        self.updateProgressHeaderInset()
        self.updateMiniPlayerInset()
        self.updateAutoScroll()
        self.syncReadAlongPreferences()
      }
      .store(in: &cancellables)

    PlayerManager.shared.$current
      .map { $0 != nil }
      .removeDuplicates()
      .sink { [weak self] hasPlayer in
        guard let self else { return }
        updateMiniPlayerInset(hasPlayer: hasPlayer)
        if !hasPlayer {
          isPlayerPresented = false
        }
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
      .sink { [weak self] _ in
        self?.catchUpCheck?.cancel()
        self?.suspendReadAlong()
        self?.flushUnsyncedProgress()  // the app may not come back to send it
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
      .sink { [weak self] _ in
        self?.resumeReadAlong()
      }
      .store(in: &cancellables)
  }

  override func onShowControlsChanged(_ isVisible: Bool) {
    autoScroller.isPaused = isVisible
    updateAutoScroll()

    if isVisible, readAlong == nil {
      supportsReadAlong = isReadAlongSupported
      refreshCatchUpOffer()
    }
  }

  override func onReaderSizeChanged() {
    guard let navigator, !preferences.scroll else { return }
    guard let locator = locationBeforeResize ?? navigator.currentLocation else { return }
    locationBeforeResize = locator

    restoreLocationTask?.cancel()
    restoreLocationTask = Task {
      try? await Task.sleep(for: .milliseconds(300))
      guard !Task.isCancelled else { return }
      locationBeforeResize = nil
      await navigator.go(to: locator, options: NavigatorGoOptions(animated: false))
    }
  }

  func updateAutoScroll() {
    if preferences.autoScrollSpeed > 0 && preferences.scroll && !autoScroller.isPaused
      && readAlong?.status.isActive != true && !isFollowingMediaOverlay
    {
      guard let vc = navigator as? UIViewController else { return }
      autoScroller.start(in: vc.view, preferences: preferences)
    } else {
      autoScroller.stop()
    }
  }

  override func onAppear() {
    PlayerManager.shared.isReaderOpen = true
    loadTask?.cancel()
    loadTask = Task {
      await loadEbook()
    }
  }

  override func onDisappear() {
    loadTask?.cancel()
    flushUnsyncedProgress()
    catchUpCheck?.cancel()
    mediaOverlayRetargetTask?.cancel()
    stopFollowingMediaOverlay()
    autoScroller.stop()
    NarrationProgressSync.openReaderBookID = nil
    PlayerManager.shared.isReaderOpen = false
    fileDownloader.cleanupTemporaryFile()
  }

  override func onReadAlongTapped() {
    if let mediaOverlayLoad {
      Task {
        await mediaOverlayLoad.value
        toggleMediaOverlayReadAlong()
      }
      return
    }

    catchUpMessage = nil
    toggleReadAlong()
    updateAutoScroll()
  }

  override func onCatchUpTapped() {
    catchUpToNarration()
  }

  override func onNowPlayingTapped() {
    let playerManager = PlayerManager.shared

    if hasAudiobook, !playerManager.isPlaying, playerManager.current?.id != bookID {
      switch source {
      case .local:
        if let bookID, let localBook = try? LocalBook.fetch(bookID: bookID) {
          playerManager.setCurrent(localBook)
        }
      case .book(let book):
        playerManager.setCurrent(book)
      case .temporary:
        break
      }
    }

    guard playerManager.current != nil else { return }
    isPlayerPresented = true
  }

  override func onMiniPlayerTapped() {
    isPlayerPresented = true
  }

  override func onCatchUpDismissed(_ scope: PositionSyncOffer.Dismissal) {
    catchUpMessage = nil
    catchUpCheck?.cancel()
    dismissCatchUpOffer(scope)
  }

  override func onTableOfContentsTapped() {
    chapters?.isPresented = true
  }

  override func onSettingsTapped() {
    AppLogger.viewModel.info("Settings tapped")
  }

  override func onProgressTapped() {
    guard page != nil else { return }
    preferences.progressDisplay = preferences.progressDisplay == .percent ? .page : .percent
  }

  override func onSearchTapped() {
    openSearch()
  }

  override func onPreferencesChanged(_ preferences: EbookReaderPreferences) {
    AppLogger.viewModel.info("Applying preferences")
    applyPreferences(preferences)
  }

  override func onTapLeft() {
    Task {
      await navigator?.goBackward()
    }
  }

  override func onTapRight() {
    Task {
      if isAtEndOfBook {
        await finishBook()
      } else {
        await navigator?.goForward()
      }
    }
  }

  override func onAutoScrollPlayPauseTapped() {
    autoScroller.isPaused.toggle()
    updateAutoScroll()
  }
}

extension EbookReaderViewModel: EPUBNavigatorDelegate, PDFNavigatorDelegate {
  func navigator(_ navigator: Navigator, locationDidChange locator: Locator) {
    updateProgress()
    updateCurrentChapterIndex()
    // A PDF reports page 1 and then the page it was on, each time its view is made. Only the last counts.
    progressSync?.cancel()
    progressSync = Task {
      guard !Task.isCancelled else { return }
      syncProgressToServer(progress)
    }
    if let vc = navigator as? UIViewController {
      autoScroller.updateCurrentScrollView(in: vc.view)
    }
    (chapterProgress as? ChapterProgressViewModel)?.onLocationChanged()
    mediaOverlayLocationChanged()
  }

  func navigator(_ navigator: Navigator, presentError error: NavigatorError) {
    AppLogger.viewModel.error("Navigator error: \(error)")
  }

  func navigatorContentInset(_ navigator: VisualNavigator) -> UIEdgeInsets? {
    guard let viewController = navigator as? UIViewController else { return nil }

    let isMiniPlayerVisible = viewController.additionalSafeAreaInsets.bottom > 0
    guard chapterProgress != nil || isMiniPlayerVisible else { return nil }

    let windowInsets = viewController.view.window?.safeAreaInsets ?? .zero
    var insets: UIEdgeInsets
    if chapterProgress != nil {
      let headerHeight = viewController.additionalSafeAreaInsets.top
      let top = headerHeight > 0 ? windowInsets.top + headerHeight : max(windowInsets.top, 40)
      insets = UIEdgeInsets(top: top, left: 0, bottom: windowInsets.bottom, right: 0)
    } else {
      insets = UIDevice.current.userInterfaceIdiom == .phone ? windowInsets : .zero
    }
    if isMiniPlayerVisible {
      insets.bottom = EbookReaderView.miniPlayerInset(safeAreaBottom: windowInsets.bottom)
    }
    return insets
  }
}
