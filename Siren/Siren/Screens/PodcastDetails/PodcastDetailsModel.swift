import API
import Combine
import SwiftUI

extension PodcastDetailsView {
  @Observable
  class Model: ObservableObject {
    let podcastID: String
    var libraryID: String?
    var title: String
    var author: String?
    var coverURL: URL?
    var description: String?
    var genres: [String]?
    var tags: [String]?
    var isLoading: Bool
    var episodesLoading: Bool = false
    var error: String?
    var isExplicit: Bool
    var language: String?
    var podcastType: String?
    var durationText: String?
    var episodeCount: Int
    var feedURL: String?

    var episodes: [Episode]
    var searchText: String
    var selectedFilter: EpisodeFilter
    var selectedSort: EpisodeSort
    var ascending: Bool

    var currentlyPlayingEpisodeID: String?
    var isPlaying: Bool

    var autoQueuePosition: PodcastAutoQueueSettings.Position = .off
    var autoQueueLimit: PodcastAutoQueueLimit = .all

    var scrollToEpisodeID: String?
    var highlightedEpisodeID: String?

    var episodesTitle: String {
      let filtered = filteredEpisodes.count
      let total = episodes.count
      if searchText.isEmpty && selectedFilter == .all {
        return "\(total) Episodes"
      } else {
        return "\(filtered)/\(total) Episodes"
      }
    }

    var filteredEpisodes: [Episode] {
      var result = episodes

      if !searchText.isEmpty {
        let query = searchText.lowercased()
        result = result.filter {
          $0.title.lowercased().contains(query)
            || ($0.description?.lowercased().contains(query) ?? false)
        }
      }

      switch selectedFilter {
      case .all:
        break
      case .incomplete:
        result = result.filter { !$0.isCompleted }
      case .complete:
        result = result.filter { $0.isCompleted }
      case .inProgress:
        result = result.filter { $0.progress > 0 && !$0.isCompleted }
      }

      result.sort { selectedSort.areInOrder($0, $1, ascending: ascending) }

      return result
    }

    func onAppear() {}
    func onPlayEpisode(_ episode: Episode) {}
    func onPlayAllEpisodes() {}
    func onDownloadAllEpisodes() {}
    func onAutoQueueChanged(_ position: PodcastAutoQueueSettings.Position, _ limit: PodcastAutoQueueLimit) {}
    func onFilterChanged(_ filter: EpisodeFilter) {}
    func onSortOptionTapped(_ sort: EpisodeSort) {
      if selectedSort == sort {
        ascending.toggle()
      } else {
        selectedSort = sort
        ascending = false
      }
    }

    init(
      podcastID: String,
      title: String = "",
      author: String? = nil,
      coverURL: URL? = nil,
      description: String? = nil,
      genres: [String]? = nil,
      tags: [String]? = nil,
      isLoading: Bool = true,
      error: String? = nil,
      isExplicit: Bool = false,
      language: String? = nil,
      podcastType: String? = nil,
      durationText: String? = nil,
      episodeCount: Int = 0,
      episodes: [Episode] = [],
      searchText: String = "",
      selectedFilter: EpisodeFilter = .all,
      selectedSort: EpisodeSort = .pubDate,
      ascending: Bool = false,
      currentlyPlayingEpisodeID: String? = nil,
      isPlaying: Bool = false
    ) {
      self.podcastID = podcastID
      self.title = title
      self.author = author
      self.coverURL = coverURL
      self.description = description
      self.genres = genres
      self.tags = tags
      self.isLoading = isLoading
      self.error = error
      self.isExplicit = isExplicit
      self.language = language
      self.podcastType = podcastType
      self.durationText = durationText
      self.episodeCount = episodeCount
      self.episodes = episodes
      self.searchText = searchText
      self.selectedFilter = selectedFilter
      self.selectedSort = selectedSort
      self.ascending = ascending
      self.currentlyPlayingEpisodeID = currentlyPlayingEpisodeID
      self.isPlaying = isPlaying
    }
  }
}
