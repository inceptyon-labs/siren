import SwiftUI

/// One of Home's sections: its title and a shelf of its books, episodes, series or authors.
struct HomeSectionView: View {
  let section: HomePage.Model.Section

  @ObservedObject private var preferences = UserPreferences.shared

  @ScaledMetric(relativeTo: .title) private var cardWidth: CGFloat = 120
  @ScaledMetric(relativeTo: .title) private var authorCardWidth: CGFloat = 80
  @ScaledMetric(relativeTo: .title) private var posterWidth: CGFloat = 200

  private var continueSectionWidth: CGFloat {
    preferences.continueSectionSize.value / 120 * cardWidth
  }

  private var continueEpisodeWidth: CGFloat {
    preferences.continueSectionSize.posterWidth / 200 * posterWidth
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      switch section.items {
      case .stats:
        ListeningStatsCard(model: ListeningStatsCardModel())
          .padding(.horizontal)

      case .playlist(let id, let items):
        playlistLink(id: id)
        playlistShelf(items)

      case .continueBooks(let model):
        title
        continueShelf(model)

      case .books(let items):
        title
        bookShelf(items)

      case .episodes(let items):
        title
        episodeShelf(items)

      case .series(let items):
        title
        seriesShelf(items)

      case .authors(let items):
        title
        authorShelf(items)
      }
    }
  }

  private var title: some View {
    Text(section.title)
      .font(.title2)
      .fontWeight(.semibold)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal)
      .accessibilityAddTraits(.isHeader)
  }

  private func playlistLink(id: String) -> some View {
    NavigationLink(value: NavigationDestination.playlist(id: id)) {
      HStack {
        Text(section.title)
          .font(.title2)
          .fontWeight(.semibold)
          .foregroundColor(.primary)
          .accessibilityAddTraits(.isHeader)

        Spacer()

        Image(systemName: "chevron.right")
          .font(.body)
          .foregroundColor(.secondary)
      }
      .padding(.horizontal)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
  }

  private func playlistShelf(_ items: [HomePage.Model.Section.PlaylistItem]) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(alignment: .top, spacing: 16) {
        ForEach(items) { item in
          switch item {
          case .book(let model):
            BookCard(model: model)
          case .episode(let model):
            EpisodePoster(model: model)
          }
        }
      }
      .padding(.horizontal)
    }
    .environment(\.coverSize, cardWidth)
  }

  @ViewBuilder
  private func continueShelf(_ model: ContinueListeningCoverFlowView.Model) -> some View {
    switch preferences.continueListeningStyle {
    case .carousel:
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(alignment: .top, spacing: 16) {
          ForEach(model.items, id: \.id) { item in
            BookCard(model: item)
          }
        }
        .padding(.horizontal)
      }
      .environment(\.coverSize, continueSectionWidth)

    case .coverFlow:
      ContinueListeningCoverFlowView(model: model)

    case .poster:
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(alignment: .top, spacing: 16) {
          ForEach(model.items, id: \.id) { item in
            BookPoster(model: BookPosterModel(book: item))
          }
        }
        .padding(.horizontal)
      }
      .environment(\.posterWidth, continueEpisodeWidth)
    }
  }

  private func bookShelf(_ items: [BookCard.Model]) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(alignment: .top, spacing: 16) {
        ForEach(items, id: \.id) { book in
          BookCard(model: book)
        }
      }
      .padding(.horizontal)
    }
    .environment(\.coverSize, cardWidth)
  }

  private func episodeShelf(_ items: [EpisodePoster.Model]) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      LazyHStack(alignment: .top, spacing: 16) {
        ForEach(items) { episode in
          EpisodePoster(model: episode)
        }
      }
      .padding(.horizontal)
    }
    .environment(\.posterWidth, section.id == "continue-listening" ? continueEpisodeWidth : nil)
  }

  private func seriesShelf(_ items: [SeriesCard.Model]) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(alignment: .top, spacing: 16) {
        ForEach(items) { series in
          SeriesCard(model: series)
        }
      }
      .padding(.horizontal)
    }
    .environment(\.itemDisplayMode, .card)
    .environment(\.coverSize, cardWidth)
  }

  private func authorShelf(_ items: [AuthorCard.Model]) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(alignment: .top, spacing: 16) {
        ForEach(items, id: \.id) { author in
          AuthorCard(model: author)
            .frame(width: authorCardWidth)
        }
      }
      .padding(.horizontal)
    }
  }
}
