import API
import Combine
import Models
import SwiftUI

struct BookDetailsView: View {
  @Environment(\.appTheme) var theme

  @StateObject var model: Model

  @State var collectionSelector: CollectionMode?
  @State private var selectedTabIndex: Int = 0
  @State var isDescriptionExpanded: Bool = false
  @State var isShowingFullScreenCover = false
  @Namespace var coverNamespace

  enum CoordinateSpaces {
    case scrollView
  }

  var body: some View {
    GeometryReader { proxy in
      if proxy.size.width > proxy.size.height, proxy.size.width >= 700 {
        landscapeLayout(
          coverWidth: proxy.leadingPanelWidth ?? proxy.size.width / 2,
          showsActionButtonsUnderCover: proxy.size.height + proxy.safeAreaInsets.bottom >= 500
        )
      } else {
        portraitLayout
      }
    }
    .background(theme.colors.background.page.ignoresSafeArea())
    .fullScreenCover(item: $model.ebookReader) { model in
      NavigationStack {
        EbookReaderView(model: model)
      }
    }
    .fullScreenCover(isPresented: $isShowingFullScreenCover) {
      if let coverURL = model.coverURL {
        FullScreenCoverView(coverURL: coverURL)
          .zoomTransition(sourceID: "cover", in: coverNamespace)
      }
    }
    .overlay {
      loadingOrError
    }
    .toolbar {
      toolbarItems
    }
    .sheet(item: $collectionSelector) { mode in
      CollectionSelectorSheet(
        model: CollectionSelectorSheetModel(bookID: model.bookID, mode: mode)
      )
    }
    .sheet(
      isPresented: Binding(
        get: { model.bookmarks?.isPresented ?? false },
        set: { newValue in model.bookmarks?.isPresented = newValue }
      )
    ) {
      if let bookmarks = model.bookmarks {
        BookmarkViewerSheet(model: bookmarks)
      }
    }
    .onAppear(perform: model.onAppear)
  }

  @ViewBuilder
  private var loadingOrError: some View {
    if model.isLoading {
      ProgressView("Loading book details...")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.colors.background.page.ignoresSafeArea())
    } else if let error = model.error {
      ContentUnavailableView {
        Label("Unable to Load Book", systemImage: "exclamationmark.triangle")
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

  private var portraitLayout: some View {
    GeometryReader { proxy in
      ScrollView {
        VStack(spacing: 0) {
          cover(offset: proxy.safeAreaInsets.top)
            .frame(height: 266 + proxy.safeAreaInsets.top)

          contentSections(showsActionButtons: true)
            .padding()
            .background(theme.colors.background.page.ignoresSafeArea())
        }
        .padding(.vertical)
      }
      .coordinateSpace(name: CoordinateSpaces.scrollView)
      .ignoresSafeArea(edges: .top)
    }
  }

  private func landscapeLayout(coverWidth: CGFloat, showsActionButtonsUnderCover: Bool) -> some View {
    HStack(spacing: 0) {
      simpleCover(width: coverWidth, showsActionButtons: showsActionButtonsUnderCover)

      ScrollView {
        contentSections(showsActionButtons: !showsActionButtonsUnderCover)
          .padding()
      }
      .background(theme.colors.background.page.ignoresSafeArea())
    }
  }

  private func contentSections(showsActionButtons: Bool) -> some View {
    VStack(spacing: 16) {
      title

      if showsActionButtons {
        actionButtons
      }

      headerSection
      MetadataSection(model: model.metadata)

      if let progressCard = model.progressCard {
        ProgressCard(model: progressCard)
      }
      if let description = model.description {
        descriptionSection(description)
      }
      if let genres = model.genres, !genres.isEmpty {
        genresSection(genres)
      }
      if let tags = model.tags, !tags.isEmpty {
        tagsSection(tags)
      }
      if !model.tabs.isEmpty {
        contentTabsSection
      }
    }
    .buttonStyle(.borderless)
  }

  private var contentTabsSection: some View {
    VStack(alignment: .leading, spacing: 12) {
      if model.tabs.count > 1 {
        Picker("Content", selection: $selectedTabIndex) {
          ForEach(Array(model.tabs.enumerated()), id: \.offset) { index, tab in
            Text(tab.title).tag(index)
          }
        }
        .pickerStyle(.segmented)
      } else if let firstTab = model.tabs.first {
        Text(firstTab.title)
          .font(.headline)
      }

      if model.tabs.indices.contains(selectedTabIndex) {
        switch model.tabs[selectedTabIndex] {
        case .chapters(let chaptersModel):
          ChaptersContent(model: chaptersModel)
        case .tracks(let tracksModel):
          TracksContent(model: tracksModel)
        case .ebooks(let ebooksModel):
          EbooksContent(model: ebooksModel)
        case .sessions(let sessionsModel):
          SessionsContent(model: sessionsModel)
        }
      }
    }
    .onChange(of: model.tabs.count) { _, newCount in
      if selectedTabIndex >= newCount {
        selectedTabIndex = 0
      }
    }
  }
}

#Preview {
  NavigationStack {
    BookDetailsView(model: .mock)
  }
}
