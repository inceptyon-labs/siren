import API
import Foundation
import Models
import SwiftData

/// Builds Home's sections in the order the person chose. It keeps the last build's cards, so the ones still
/// shown keep their state, and the discover books, so they change only on a refresh.
final class HomeSectionBuilder {
  typealias Section = HomePage.Model.Section

  private let playerManager = PlayerManager.shared
  private let preferences = UserPreferences.shared

  private var discoverBooks: [Book] = []
  private var continueListening: ContinueListeningCoverFlowView.Model?
  private var continueReading: ContinueListeningCoverFlowView.Model?
  private var continueListeningEpisodePosters: [EpisodePoster.Model] = []

  func forgetDiscoverBooks() {
    discoverBooks = []
  }

  func buildSections(
    personalizedSections: [Personalized.Section],
    continueListeningBooks: [Book],
    continueListeningEpisodes: [Podcast],
    pinnedPlaylist: Playlist?,
    onBookRemoved: @escaping (_ bookID: String) -> Void
  ) -> [Section] {
    let sectionsByID = buildPersonalizedSections(personalizedSections)

    let isPodcastLibrary = Audiobookshelf.shared.libraries.current?.mediaType == .podcast
    let continueListeningSection =
      isPodcastLibrary
      ? buildEpisodesContinueListeningSection(continueListeningEpisodes)
        ?? buildBooksContinueListeningSection(continueListeningBooks, onBookRemoved: onBookRemoved)
      : buildBooksContinueListeningSection(continueListeningBooks, onBookRemoved: onBookRemoved)
        ?? buildEpisodesContinueListeningSection(continueListeningEpisodes)
    let continueReadingSection = buildContinueReadingSection(personalizedSections)
    let pinnedPlaylistSection = buildPinnedPlaylistSection(pinnedPlaylist)

    var orderedSections: [Section] = []

    for sectionID in preferences.homeSections {
      switch sectionID {
      case .listeningStats:
        orderedSections.append(Section(id: "listening-stats", title: "", items: .stats))

      case .pinnedPlaylist:
        if let pinnedPlaylistSection {
          orderedSections.append(pinnedPlaylistSection)
        }

      case .continueListening:
        if let continueListeningSection {
          orderedSections.append(continueListeningSection)
        }

      case .continueReading:
        if let continueReadingSection {
          orderedSections.append(continueReadingSection)
        }

      default:
        if let section = sectionsByID[sectionID.rawValue] {
          orderedSections.append(section)
        }
      }
    }

    return orderedSections
  }

  /// The server's shelves that are turned on, without Continue Listening and Continue Reading.
  private func buildPersonalizedSections(_ personalizedSections: [Personalized.Section]) -> [String: Section] {
    let enabledSections = Set(preferences.homeSections.map(\.rawValue))

    var sectionsByID: [String: Section] = [:]

    for section in personalizedSections {
      guard enabledSections.contains(section.id), let items = buildItems(of: section) else { continue }

      sectionsByID[section.id] = .init(
        id: section.id,
        title: HomeSection(rawValue: section.id)?.displayName ?? section.label,
        items: items
      )
    }

    return sectionsByID
  }

  private func buildItems(of section: Personalized.Section) -> Section.Items? {
    switch section.entities {
    case .books(let items):
      if section.id == "continue-listening" || section.id == "continue-reading" {
        return nil
      } else if section.id == "continue-series" {
        return .books(items.map({ BookCardModel($0, sortBy: .title, options: .showSequence) }))
      } else if section.id == "discover" {
        if discoverBooks.isEmpty {
          discoverBooks = items
        }
        return .books(discoverBooks.map({ BookCardModel($0, sortBy: .title) }))
      } else {
        return .books(items.map({ BookCardModel($0, sortBy: .title) }))
      }

    case .series(let items):
      return .series(items.map { SeriesCardModel(series: $0) })

    case .authors(let items):
      return .authors(items.map { AuthorCardModel(author: $0) })

    case .podcasts(let items):
      return .books(items.map { PodcastCardModel($0, sortBy: nil) })

    case .episodes(let items):
      guard section.id != "continue-listening" else { return nil }
      let episodes = items.compactMap { podcast in
        podcast.recentEpisode.map { EpisodePosterModel(podcast: podcast, episode: $0) }
      }
      return episodes.isEmpty ? nil : .episodes(episodes)

    case .unknown:
      return nil
    }
  }

  private func buildBooksContinueListeningSection(
    _ continueListeningBooks: [Book],
    onBookRemoved: @escaping (_ bookID: String) -> Void
  ) -> Section? {
    let existingModels: [String: ContinueListeningBookCardModel]
    if let continueListening {
      existingModels = Dictionary(
        continueListening.items.compactMap { item in
          guard let cardModel = item as? ContinueListeningBookCardModel else { return nil }
          return (cardModel.id, cardModel)
        },
        uniquingKeysWith: { first, _ in first }
      )
    } else {
      existingModels = [:]
    }

    let booksToDisplay = continueListeningBooks.filter { book in
      MediaProgress.progress(for: book.id) < 1.0
    }

    var models: [ContinueListeningBookCardModel] = []

    if let currentPlayerID = playerManager.current?.id,
      !booksToDisplay.contains(where: { $0.id == currentPlayerID }),
      let currentLocalBook = try? LocalBook.fetch(bookID: currentPlayerID),
      !currentLocalBook.hasImportedNarration
    {
      if let existingModel = existingModels[currentPlayerID] {
        models.append(existingModel)
      } else {
        let model = ContinueListeningBookCardModel(
          localBook: currentLocalBook,
          onRemoved: { onBookRemoved(currentPlayerID) }
        )
        models.append(model)
      }
    }

    for book in booksToDisplay {
      let model: ContinueListeningBookCardModel

      if let existingModel = existingModels[book.id] {
        model = existingModel
      } else {
        model = ContinueListeningBookCardModel(
          book: book,
          onRemoved: { onBookRemoved(book.id) }
        )
      }

      models.append(model)
    }

    let sorted = models.sorted(by: <)

    guard !sorted.isEmpty else { return nil }

    let model = continueListening ?? .init(items: sorted)
    model.items = sorted
    continueListening = model

    return Section(
      id: "continue-listening",
      title: String(localized: "Continue Listening"),
      items: .continueBooks(model)
    )
  }

  private func buildContinueReadingSection(_ personalizedSections: [Personalized.Section]) -> Section? {
    var books: [BookCard.Model] = []

    if let section = personalizedSections.first(where: { $0.id == "continue-reading" }),
      case .books(let items) = section.entities
    {
      books = items.map({ BookCardModel($0, sortBy: .title) })
    }

    if let currentPlayerID = playerManager.current?.id,
      !books.contains(where: { $0.id == currentPlayerID }),
      let currentLocalBook = try? LocalBook.fetch(bookID: currentPlayerID),
      currentLocalBook.hasImportedNarration
    {
      books.insert(BookCardModel(currentLocalBook), at: 0)
    }

    guard !books.isEmpty else { return nil }

    let model = continueReading ?? .init(items: books)
    model.items = books
    continueReading = model

    return Section(
      id: "continue-reading",
      title: HomeSection.continueReading.displayName,
      items: .continueBooks(model)
    )
  }

  private func buildEpisodesContinueListeningSection(_ continueListeningEpisodes: [Podcast]) -> Section? {
    let existingModels = Dictionary(
      continueListeningEpisodePosters.map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first }
    )

    var models: [EpisodePoster.Model] = []

    if let currentPlayerID = playerManager.current?.id,
      !continueListeningEpisodes.contains(where: { $0.recentEpisode?.id == currentPlayerID })
    {
      if let existingModel = existingModels[currentPlayerID] {
        models.append(existingModel)
      } else if let episode = try? LocalEpisode.fetch(episodeID: currentPlayerID),
        let model = EpisodePosterModel(localEpisode: episode)
      {
        models.append(model)
      }
    }

    for podcast in continueListeningEpisodes {
      guard let episode = podcast.recentEpisode, MediaProgress.progress(for: episode.id) < 1.0 else { continue }
      models.append(existingModels[episode.id] ?? EpisodePosterModel(podcast: podcast, episode: episode))
    }

    continueListeningEpisodePosters = models

    guard !models.isEmpty else { return nil }

    return Section(
      id: "continue-listening",
      title: String(localized: "Continue Listening"),
      items: .episodes(models)
    )
  }

  private func buildPinnedPlaylistSection(_ pinnedPlaylist: Playlist?) -> Section? {
    guard let playlist = pinnedPlaylist else { return nil }
    guard !playlist.items.isEmpty else { return nil }

    let models: [Section.PlaylistItem] = playlist.items.map { item in
      switch item.libraryItem {
      case .book(let book):
        return .book(BookCardModel(book, sortBy: .title))
      case .podcast(let podcast):
        if let episode = item.episode {
          return .episode(EpisodePosterModel(podcast: podcast, episode: episode))
        } else {
          return .book(
            BookCard.Model(
              id: podcast.id,
              title: podcast.title,
              cover: Cover.Model(url: podcast.coverURL(raw: true)),
              author: podcast.author
            )
          )
        }
      }
    }

    return Section(
      id: "pinned-playlist",
      title: playlist.name,
      items: .playlist(id: playlist.id, items: models)
    )
  }
}
