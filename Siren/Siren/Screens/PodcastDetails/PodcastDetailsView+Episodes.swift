import SwiftUI

extension PodcastDetailsView {
  var episodesSection: some View {
    Group {
      if model.episodesLoading {
        HStack {
          Spacer()
          ProgressView("Loading episodes...")
            .padding(.vertical, 40)
          Spacer()
        }
      } else {
        episodesContent
      }
    }
  }

  private var episodesContent: some View {
    VStack(alignment: .leading, spacing: 12) {
      episodesHeader
      filterAndSortControls
      searchField
      episodeList
    }
  }

  private var episodesHeader: some View {
    HStack {
      Text(model.episodesTitle)
        .font(.headline)
      Spacer()
      Button {
        model.onPlayAllEpisodes()
      } label: {
        Label("Play", systemImage: "play.fill")
          .font(.caption)
          .fontWeight(.medium)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .foregroundStyle(Color.accentColor)
          .background(Color.accentColor.opacity(0.15))
          .clipShape(.capsule)
      }
      .buttonStyle(.plain)
      .disabled(model.filteredEpisodes.allSatisfy(\.isCompleted))
    }
    .padding(.horizontal)
  }

  private var filterAndSortControls: some View {
    HStack {
      Picker("Filter", selection: Binding(get: { model.selectedFilter }, set: { model.onFilterChanged($0) })) {
        ForEach(Model.EpisodeFilter.allCases, id: \.self) { filter in
          Text(filter.title).tag(filter)
        }
      }
      .pickerStyle(.menu)

      Spacer()

      Menu {
        ForEach(Model.EpisodeSort.allCases, id: \.self) { sort in
          Button {
            model.onSortOptionTapped(sort)
          } label: {
            if model.selectedSort == sort {
              Label(
                sort.title,
                systemImage: model.ascending ? "chevron.up" : "chevron.down"
              )
            } else {
              Text(sort.title)
            }
          }
        }
      } label: {
        Label(
          model.selectedSort.title,
          systemImage: model.ascending ? "chevron.up" : "chevron.down"
        )
        .font(.subheadline)
      }
    }
    .padding(.horizontal)
  }

  private var searchField: some View {
    TextField("Search episodes", text: $model.searchText)
      .textFieldStyle(.roundedBorder)
      .padding(.horizontal)
  }

  private var episodeList: some View {
    LazyVStack(spacing: 0) {
      ForEach(model.filteredEpisodes) { episode in
        episodeLink(episode)
        Divider()
      }
    }
  }

  @ViewBuilder private func episodeLink(_ episode: Model.Episode) -> some View {
    let selector = episode.contextMenu?.collectionSelector

    NavigationLink {
      PodcastEpisodeDetailView(
        model: PodcastEpisodeDetailViewModel(
          podcastID: model.podcastID,
          podcastTitle: model.title,
          podcastAuthor: model.author,
          coverURL: model.coverURL,
          episode: episode
        )
      )
    } label: {
      PodcastEpisodeRow(
        episode: episode,
        isCurrentlyPlaying: episode.id == model.currentlyPlayingEpisodeID && model.isPlaying,
        onPlay: { model.onPlayEpisode(episode) }
      )
      .padding(.horizontal)
    }
    .buttonStyle(.plain)
    .contextMenu {
      if let contextMenu = episode.contextMenu {
        PodcastEpisodeContextMenu(model: contextMenu)
      }
    }
    .menuOrder(.priority)
    .podcastEpisodeAccessibilityActions(
      episodeID: episode.id,
      menu: episode.contextMenu
    )
    .sheet(
      item: Binding(
        get: { selector },
        set: { episode.contextMenu?.collectionSelector = $0 }
      )
    ) { sheetModel in
      CollectionSelectorSheet(model: sheetModel)
    }
    .background(
      episode.id == model.highlightedEpisodeID
        ? Color.accentColor.opacity(0.15)
        : Color.clear
    )
    .clipShape(.rect(cornerRadius: 8))
    .id(episode.id)
  }
}
