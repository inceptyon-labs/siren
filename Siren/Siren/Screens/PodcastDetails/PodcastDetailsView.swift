import API
import Combine
import SwiftUI

struct PodcastDetailsView: View {
  @Environment(\.appTheme) var theme

  private let audiobookshelf = Audiobookshelf.shared

  @StateObject var model: Model

  @State var isDescriptionExpanded = false
  @State var isShowingFullScreenCover = false
  @State private var layoutSize: CGSize?

  enum CoordinateSpaces {
    case scrollView
  }

  var body: some View {
    GeometryReader { proxy in
      let size = layoutSize ?? proxy.size
      if size.width > size.height, size.width >= 700 {
        landscapeLayout(coverWidth: proxy.leadingPanelWidth ?? 300)
      } else {
        portraitLayout
      }
    }
    .background {
      GeometryReader { proxy in
        Color.clear
          .onChange(of: proxy.size, initial: true) { _, size in
            layoutSize = size
          }
      }
      .ignoresSafeArea(.keyboard)
    }
    .background(theme.colors.background.page.ignoresSafeArea())
    .fullScreenCover(isPresented: $isShowingFullScreenCover) {
      if let coverURL = model.coverURL {
        FullScreenCoverView(coverURL: coverURL)
      }
    }
    .overlay {
      if model.isLoading {
        ProgressView("Loading podcast details...")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(theme.colors.background.page.ignoresSafeArea())
      } else if let error = model.error {
        ContentUnavailableView {
          Label("Unable to Load Podcast", systemImage: "exclamationmark.triangle")
        } description: {
          Text(error)
        } actions: {
          Button("Try Again") {
            model.onAppear()
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.colors.background.page.ignoresSafeArea())
      }
    }
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        autoQueueMenu
      }

      if #available(iOS 26.0, *) {
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
      }

      if let feedURL = model.feedURL,
        let userType = audiobookshelf.authentication.server?.userType,
        [.root, .admin].contains(userType)
      {
        ToolbarItem(placement: .topBarTrailing) {
          NavigationLink(
            value: NavigationDestination.podcastFeed(
              podcastID: model.podcastID,
              podcastTitle: model.title,
              coverURL: model.coverURL,
              feedURL: feedURL
            )
          ) {
            Label("Find Episodes", systemImage: "plus.magnifyingglass")
          }
          .tint(.primary)
        }

        if #available(iOS 26.0, *) {
          ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
      }

      if audiobookshelf.authentication.server?.permissions?.download == true {
        ToolbarItem(placement: .topBarTrailing) {
          ConfirmationButton(
            confirmation: .init(
              title: "Download \(model.selectedFilter.title)?",
              message: "This will download \(model.filteredEpisodes.count) episodes.",
              action: "Download"
            ),
            action: model.onDownloadAllEpisodes
          ) {
            Label("Download All", systemImage: "arrow.down.circle")
          }
          .tint(.primary)
        }
      }
    }
    .onAppear(perform: model.onAppear)
  }

  private func scrollToEpisode(id: String?, proxy: ScrollViewProxy) {
    guard let id else { return }
    Task {
      try? await Task.sleep(for: .milliseconds(300))
      withAnimation {
        proxy.scrollTo(id, anchor: .center)
      }
      try? await Task.sleep(for: .milliseconds(400))
      withAnimation { model.highlightedEpisodeID = id }
      model.scrollToEpisodeID = nil
    }
  }

  private var portraitLayout: some View {
    GeometryReader { proxy in
      ScrollViewReader { scrollProxy in
        ScrollView {
          VStack(spacing: 0) {
            cover(offset: proxy.safeAreaInsets.top)
              .frame(height: 266 + proxy.safeAreaInsets.top)

            contentSections
              .padding(.vertical)
              .background(theme.colors.background.page.ignoresSafeArea())
          }
          .padding(.vertical)
        }
        .coordinateSpace(name: CoordinateSpaces.scrollView)
        .ignoresSafeArea(edges: .top)
        .onChange(of: model.scrollToEpisodeID) { _, id in
          scrollToEpisode(id: id, proxy: scrollProxy)
        }
      }
    }
  }

  private func landscapeLayout(coverWidth: CGFloat) -> some View {
    HStack(spacing: 0) {
      simpleCover(width: coverWidth)

      ScrollViewReader { scrollProxy in
        ScrollView {
          contentSections
            .padding(.vertical)
        }
        .background(theme.colors.background.page.ignoresSafeArea())
        .onChange(of: model.scrollToEpisodeID) { _, id in
          scrollToEpisode(id: id, proxy: scrollProxy)
        }
      }
    }
  }

  private var contentSections: some View {
    VStack(spacing: 16) {
      VStack(spacing: 16) {
        title

        metadataSection

        if let description = model.description {
          descriptionSection(description)
        }
        if let genres = model.genres, !genres.isEmpty {
          genresSection(genres)
        }
        if let tags = model.tags, !tags.isEmpty {
          tagsSection(tags)
        }
      }
      .padding(.horizontal)

      episodesSection
    }
  }
}

#Preview {
  NavigationStack {
    PodcastDetailsView(model: .mock)
  }
}
