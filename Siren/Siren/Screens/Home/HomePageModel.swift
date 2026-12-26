import API
import Combine
import Logging
import Models
import SirenKit  // SIREN
import SwiftData
import SwiftUI
import WidgetKit

final class HomePageModel: HomePage.Model {
  private let downloadManager = DownloadManager.shared
  private let preferences = UserPreferences.shared
  private let pinnedPlaylistManager = PinnedPlaylistManager.shared

  private var cancellables = Set<AnyCancellable>()

  private var continueListeningBooks: [Book] = []
  private var continueListeningEpisodes: [Podcast] = []
  private var personalizedSections: [Personalized.Section] = []
  private var pinnedPlaylist: Playlist?
  private var fetchingLibraryID: String?
  private var sectionBuilder = HomeSectionBuilder()

  init() {
    super.init()
    loadCachedContent()

    Audiobookshelf.shared.libraries.objectWillChange
      .receive(on: RunLoop.main)
      .sink { [weak self] _ in
        self?.availableLibraries = Audiobookshelf.shared.libraries.libraries.map {
          LibraryItem(id: $0.id, name: $0.name)
        }
      }
      .store(in: &cancellables)

    NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
      .sink { [weak self] _ in
        Task {
          await self?.fetchRemoteContent()
        }
      }
      .store(in: &cancellables)

    pinnedPlaylistManager.objectWillChange
      .sink { [weak self] _ in
        Task {
          await self?.fetchPinnedPlaylist()
          self?.rebuildSections()
        }
      }
      .store(in: &cancellables)
  }

  override func onAppear() {
    Task {
      await fetchRemoteContent()
    }

    downloadManager.updateDownloadStates()
  }

  override func refresh() async {
    if Audiobookshelf.shared.libraries.current != nil {
      _ = try? await Audiobookshelf.shared.filterData.fetch()
    }
    sectionBuilder.forgetDiscoverBooks()
    await fetchRemoteContent()
  }

  override func onReset(_ shouldRefresh: Bool) {
    continueListeningBooks = []
    continueListeningEpisodes = []
    personalizedSections = []
    pinnedPlaylist = nil
    sectionBuilder = HomeSectionBuilder()
    sections = []
    isLoading = false

    if shouldRefresh {
      loadCachedContent()
      onAppear()
    }
  }

  override func onLibrarySelected(_ id: String) {
    guard let library = Audiobookshelf.shared.libraries.libraries.first(where: { $0.id == id }) else { return }
    Audiobookshelf.shared.libraries.current = library
  }

  override func onToggleAlternativeURL() {
    guard let server = Audiobookshelf.shared.authentication.server else { return }
    Audiobookshelf.shared.authentication.setUsingAlternativeURL(
      server.id,
      isUsing: !server.isUsingAlternativeURL
    )
  }

  override func onPreferencesChanged() {
    rebuildSections()
    if let current = dailyGoal?.current {
      dailyGoal = (current: current, goal: preferences.dailyGoalMinutes)
    }
  }
}

extension HomePageModel {
  private func fetchPinnedPlaylist() async {
    do {
      pinnedPlaylist = try await pinnedPlaylistManager.fetch()
    } catch {
      AppLogger.viewModel.error("Failed to fetch pinned playlist: \(error)")
    }
  }
}

extension HomePageModel {
  private func processSections(_ personalized: [Personalized.Section]) {
    personalizedSections = personalized
    continueListeningBooks = []
    continueListeningEpisodes = []

    for section in personalized {
      if section.id == "continue-listening" {
        if case .books(let items) = section.entities {
          continueListeningBooks = items
          WatchConnectivityManager.shared.syncContinueListening(books: items)
        } else if case .episodes(let items) = section.entities {
          continueListeningEpisodes = items
        }
        break
      }
    }

    rebuildSections()
  }

  private func rebuildSections() {
    guard Audiobookshelf.shared.libraries.current != nil else {
      self.sections = []
      return
    }

    self.sections = sectionBuilder.buildSections(
      personalizedSections: personalizedSections,
      continueListeningBooks: continueListeningBooks,
      continueListeningEpisodes: continueListeningEpisodes,
      pinnedPlaylist: pinnedPlaylist,
      onBookRemoved: { [weak self] bookID in
        guard let self else { return }
        self.continueListeningBooks = self.continueListeningBooks.filter({ $0.id != bookID })
        self.rebuildSections()
      }
    )

    WatchConnectivityManager.shared.syncContinueListening(
      books: continueListeningBooks,
      episodes: continueListeningEpisodes
    )
    WatchConnectivityManager.shared.syncHomeSections(
      sections: personalizedSections,
      enabledSections: preferences.homeSections
    )
    saveRecentBooksToWidget()
  }
}

extension HomePageModel {
  private func loadCachedContent() {
    availableLibraries = Audiobookshelf.shared.libraries.libraries.map { LibraryItem(id: $0.id, name: $0.name) }

    guard Audiobookshelf.shared.libraries.current != nil else { return }

    if let cachedPlaylist = pinnedPlaylistManager.loadCached() {
      pinnedPlaylist = cachedPlaylist
    }

    guard let personalized = Audiobookshelf.shared.libraries.getCachedPersonalized() else {
      return
    }

    processSections(personalized.sections)
  }

  private func fetchRemoteContent() async {
    guard let libraryID = Audiobookshelf.shared.libraries.current?.id else { return }
    // SIREN: two profiles on one server have the same library ids, so the account is part of the key
    let serverID = Audiobookshelf.shared.authentication.server?.id
    let fetchID = "\(serverID ?? "")/\(libraryID)"
    guard fetchingLibraryID != fetchID else { return }

    fetchingLibraryID = fetchID

    defer {
      if fetchingLibraryID == fetchID {
        fetchingLibraryID = nil
        isLoading = false
      }
    }

    if sections.isEmpty {
      isLoading = true
    }

    do {
      let data = try await Audiobookshelf.shared.authentication.authorize()
      // SIREN: after a switch to another account, its database must not get this one's progress and bookmarks
      guard Audiobookshelf.shared.authentication.server?.id == serverID else { return }
      let unsent = logFailedSave(to: AppLogger.viewModel) {  // SIREN
        try MediaProgress.syncFromAPI(
          userData: data.user,
          currentPlayingBookID: PlayerManager.shared.current?.id
        )
      }
      OfflineProgress.send(unsent ?? [])  // SIREN
      downloadManager.removeCompleted()
      logFailedSave(to: AppLogger.viewModel) {  // SIREN
        try Bookmark.syncFromAPI(userData: data.user, deleted: BookmarkSyncQueue.shared.pendingDeletes)
      }

      BookmarkSyncQueue.shared.syncPending()

      let version = data.serverSettings.version
      if version.compare("2.22.0", options: .numeric) == .orderedAscending {
        error =
          "Some features may be limited on server version \(version). For the best experience, please update your server."
      }

      async let pinnedPlaylistFetch: Void = fetchPinnedPlaylist()
      let personalized = try await Audiobookshelf.shared.libraries.fetchPersonalized()
      guard personalized.libraryID == Audiobookshelf.shared.libraries.current?.id,
        Audiobookshelf.shared.authentication.server?.id == serverID  // SIREN
      else { return }
      await pinnedPlaylistFetch

      processSections(personalized.sections)
    } catch {
      AppLogger.viewModel.error("Failed to fetch personalized content: \(error)")
    }

    Task {
      if let stats = try? await Audiobookshelf.shared.authentication.fetchListeningStats(),
        Audiobookshelf.shared.authentication.server?.id == serverID  // SIREN
      {
        dailyGoal = (current: stats.today, goal: preferences.dailyGoalMinutes)
      }
    }
  }
}

extension HomePageModel {
  private func saveRecentBooksToWidget() {
    struct BookEntry: Codable {
      let bookID: String
      let title: String
      let author: String
      let coverURL: URL?
    }

    let sharedDefaults = UserDefaults(suiteName: "group.com.inceptyon.siren")  // SIREN: Siren identifiers

    do {
      let allProgress = try MediaProgress.fetchAll()
      let sortedProgress =
        allProgress
        .filter { !$0.isFinished }
        .sorted { $0.lastUpdate > $1.lastUpdate }

      let continueListeningByID = Dictionary(
        continueListeningBooks.map { ($0.id, $0) },
        uniquingKeysWith: { first, _ in first }
      )

      var books: [BookEntry] = []

      for progress in sortedProgress {
        guard books.count < 5 else { break }

        if let localBook = try? LocalBook.fetch(bookID: progress.bookID) {
          let book = BookEntry(
            bookID: localBook.bookID,
            title: localBook.title,
            author: localBook.authorNames,
            coverURL: localBook.coverURL
          )
          books.append(book)
        } else if let remoteBook = continueListeningByID[progress.bookID] {
          let book = BookEntry(
            bookID: remoteBook.id,
            title: remoteBook.title,
            author: remoteBook.authorName ?? "",
            coverURL: remoteBook.coverURL()
          )
          books.append(book)
        }
      }

      let data = try JSONEncoder().encode(books)
      sharedDefaults?.set(data, forKey: "recentBooks")
      WidgetCenter.shared.reloadAllTimelines()
    } catch {
      AppLogger.viewModel.error("Failed to save recent books for the widget: \(error)")  // SIREN
    }
  }
}
