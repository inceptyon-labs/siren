import API
import Combine
import SwiftUI

struct LibraryPage: View {
  @Environment(\.appTheme) var theme
  @ObservedObject private var preferences = UserPreferences.shared

  @ObservedObject var model: Model

  var body: some View {
    if model.isRoot {
      content
        .conditionalSearchable(
          text: $model.search.searchText,
          prompt: "Search books, series, and authors"
        )
        .refreshable {
          await model.refresh()
        }
    } else {
      content
    }
  }

  var content: some View {
    Group {
      if model.isRoot && !model.search.searchText.isEmpty {
        SearchView(model: model.search)
      } else {
        itemsOrPlaceholder
      }
    }
    .background(theme.colors.background.page.ignoresSafeArea())
    .navigationTitle(navigationTitle)
    .sheet(isPresented: $model.showingFilterSelection) {
      if let filters = model.filters {
        NavigationStack {
          FilterPicker(model: filters)
        }
      }
    }
    .sheet(item: $model.collectionSelector) { selector in
      CollectionSelectorSheet(model: selector)
    }
    .toolbar {
      toolbarItems
    }
    .onAppear {
      model.onAppear()
    }
    .onChange(of: preferences.libraryFilter) { _, newFilter in
      guard model.isRoot else { return }
      model.onFilterPreferenceChanged(newFilter)
    }
  }

  @ViewBuilder
  private var itemsOrPlaceholder: some View {
    if model.isLoading && model.items.isEmpty {
      ProgressView("Loading books...")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if model.items.isEmpty, let error = model.loadError {
      // SIREN
      SirenLoadError(
        title: model.kind == .podcasts ? "Couldn't Load Podcasts" : "Couldn't Load Books",
        message: error,
        onRetry: model.onAppear
      )
    } else if model.items.isEmpty, !model.isLoading, model.filters?.selectedFilter != nil {
      ContentUnavailableView(
        "No Books Found",
        systemImage: "magnifyingglass",
        description: Text("No books match your search.")
      )
    } else if model.items.isEmpty, !model.isLoading {
      ContentUnavailableView(
        "No Books Found",
        systemImage: "books.vertical",
        description: Text("Your library appears to be empty or no library is selected.")
      )
    } else {
      libraryView
    }
  }

  @ToolbarContentBuilder
  private var toolbarItems: some ToolbarContent {
    if let books = model.books, books.isSelecting {
      ToolbarItem(placement: .topBarLeading) {
        Button {
          books.onCancelSelectTapped()
        } label: {
          Text("Cancel")
        }
        .tint(.primary)
      }
    } else if model.isRoot {
      ToolbarItem(placement: .topBarLeading) {
        Button {
          model.onFilterButtonTapped()
        } label: {
          Label(
            model.filters?.selectedFilter?.title ?? "All",
            systemImage: model.filters?.selectedFilter?.title == nil
              ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
          )
        }
        .tint(.primary)
      }
    } else if let books = model.books, books.actions.contains(.downloadAll) {  // SIREN: podcast pages don't have it
      ToolbarItem(placement: .topBarTrailing) {
        ConfirmationButton(
          confirmation: .init(
            title: "Download All Books",
            message: "This will download all books in this collection. This may use significant storage space.",
            action: "Download All"
          ),
          action: books.onDownloadAllTapped
        ) {
          Label("Download All", systemImage: "arrow.down.circle")
        }
        .tint(.primary)
      }

      if #available(iOS 26.0, *) {
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
      }
    }

    ToolbarItem(placement: .topBarTrailing) {
      LibraryOptionsMenu(model: model)
    }
  }

  var libraryView: some View {
    ScrollView {
      VStack {
        if let countLabel {
          countLabel
            .font(.title2.bold())
            .foregroundColor(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        if model.isRoot {
          LibraryView(
            items: model.items,
            displayMode: preferences.libraryDisplayMode == .card ? .grid : .list,
            hasMorePages: model.hasMorePages,
            pageLoadFailed: model.pageLoadFailed,
            onLoadMore: model.loadNextPageIfNeeded,
            isSelecting: model.isSelecting,
            selectedIDs: model.selectedIDs,
            onToggleSelection: model.books?.onToggleSelection
          )
        } else {
          LibraryView(
            items: model.items,
            displayMode: preferences.libraryDisplayMode == .card ? .grid : .list,
            hasMorePages: model.hasMorePages,
            pageLoadFailed: model.pageLoadFailed,
            onLoadMore: model.loadNextPageIfNeeded,
            isSelecting: model.isSelecting,
            selectedIDs: model.selectedIDs,
            onToggleSelection: model.books?.onToggleSelection
          )
          .searchable(
            text: $model.search.searchText,
            prompt: "Filter books"
          )
          .onChange(of: model.search.searchText) { _, newValue in
            model.onSearchChanged(newValue)
          }
        }
      }
      .padding(.horizontal)
      .padding(.top)
      .padding(.bottom, 80)
      .environment(\.itemDisplayMode, preferences.libraryDisplayMode)
    }
  }

  var countLabel: Text? {
    if model.isSelecting {
      return Text("\(model.selectedIDs.count) of \(model.selectableCount) selected")
    } else if let total = model.totalCount {
      switch model.kind {
      case .books:
        return Text("^[\(total) book](inflect: true)")
      case .podcasts:
        return Text("^[\(total) podcast](inflect: true)")
      }
    } else {
      return nil
    }
  }

  var navigationTitle: String {
    if model.isRoot {
      ""
    } else if model.isSelecting {
      selectionTitle
    } else {
      model.title
    }
  }

  var selectionTitle: String {
    if model.selectedIDs.isEmpty {
      String(localized: "Select Items")
    } else {
      String(localized: "\(model.selectedIDs.count) Selected")
    }
  }
}

extension LibraryPage {
  @Observable
  class Model: ObservableObject {
    enum Kind {
      case books
      case podcasts
    }

    struct Actions: OptionSet {
      let rawValue: Int

      static let markAsFinished = Actions(rawValue: 1 << 0)
      static let resetProgress = Actions(rawValue: 1 << 1)
      static let addToPlaylist = Actions(rawValue: 1 << 2)
      static let addToCollection = Actions(rawValue: 1 << 3)
      static let playAll = Actions(rawValue: 1 << 4)
      static let downloadAll = Actions(rawValue: 1 << 5)  // SIREN
    }

    var isLoading: Bool
    var hasMorePages: Bool
    var pageLoadFailed: Bool = false
    var loadError: String?  // SIREN: why there is nothing to show
    var totalCount: Int?
    var kind: Kind = .books

    var isRoot: Bool

    var sortOptions: [SortBy]
    var currentSort: SortBy?
    var ascending: Bool = true

    var title: String

    var items: [LibraryView.Item]
    var search: SearchView.Model

    var showCollapseSeries: Bool
    var actions: Actions = []

    var filters: FilterPicker.Model?
    var showingFilterSelection: Bool = false

    var isSelecting: Bool = false
    var selectedIDs: [String] = []
    var collectionSelector: CollectionSelectorSheet.Model?
    var queueChoice: QueueChoice?

    var selectableCount: Int {
      items.count { if case .book = $0 { true } else { false } }
    }

    /// The model with the actions only books have, such as selecting and queueing. Nil for podcasts.
    var books: LibraryPageModel? { self as? LibraryPageModel }

    func onAppear() {}
    func refresh() async {}
    func onSortOptionTapped(_ sortBy: SortBy) {}
    func onSearchChanged(_ searchText: String) {}
    func loadNextPageIfNeeded() {}
    func onDisplayModeTapped() {}
    func onFilterButtonTapped() {}
    func onFilterPreferenceChanged(_ filter: FilterPicker.Model.Filter) {}

    init(
      isLoading: Bool = true,
      hasMorePages: Bool = false,
      isRoot: Bool = true,
      sortOptions: [SortBy] = [],
      currentSort: SortBy? = nil,
      showCollapseSeries: Bool = false,
      items: [LibraryView.Item] = [],
      search: SearchView.Model = SearchView.Model(),
      filters: FilterPicker.Model? = nil,
      title: String = "Library"
    ) {
      self.isLoading = isLoading
      self.hasMorePages = hasMorePages
      self.isRoot = isRoot
      self.sortOptions = sortOptions
      self.showCollapseSeries = showCollapseSeries
      self.currentSort = currentSort
      self.items = items
      self.search = search
      self.filters = filters
      self.title = title
    }
  }
}

extension LibraryPage.Model: Hashable {
  static func == (lhs: LibraryPage.Model, rhs: LibraryPage.Model) -> Bool {
    ObjectIdentifier(lhs) == ObjectIdentifier(rhs)
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(ObjectIdentifier(self))
  }
}

extension LibraryPage.Model {
  static var mock: LibraryPage.Model {
    let sampleItems: [LibraryView.Item] = [
      .book(
        BookCard.Model(
          title: "The Lord of the Rings",
          details: "J.R.R. Tolkien",
          cover: Cover.Model(url: URL(string: "https://m.media-amazon.com/images/I/51YHc7SK5HL._SL500_.jpg"))
        )
      ),
      .book(
        BookCard.Model(
          title: "Dune",
          details: "Frank Herbert",
          cover: Cover.Model(url: URL(string: "https://m.media-amazon.com/images/I/41rrXYM-wHL._SL500_.jpg"))
        )
      ),
      .series(SeriesCard.Model.mock),
      .book(
        BookCard.Model(
          title: "Foundation",
          details: "Isaac Asimov",
          cover: Cover.Model(url: URL(string: "https://m.media-amazon.com/images/I/51I5xPlDi9L._SL500_.jpg"))
        )
      ),
    ]

    let model = LibraryPage.Model(items: sampleItems)
    model.totalCount = sampleItems.count
    return model
  }
}

extension SortBy {
  var displayTitle: LocalizedStringResource {
    switch self {
    case .title: "Title"
    case .authorName: "Author Name"
    case .authorNameLF: "Author (Last, First)"
    case .author: "Author"
    case .publishedYear: "Published Year"
    case .addedAt: "Date Added"
    case .size: "File Size"
    case .duration: "Duration"
    case .numEpisodes: "# of Episodes"
    case .updatedAt: "Last Updated"
    case .progress: "Progress: Last Update"
    case .progressFinishedAt: "Progress: Finished"
    case .progressCreatedAt: "Progress: Started"
    case .birthtime: "File Birthtime"
    case .modified: "File Modified"
    case .random: "Randomly"
    }
  }
}

#Preview("LibraryPage - Loading") {
  LibraryPage(model: .init(isLoading: true))
}

#Preview("LibraryPage - Empty") {
  LibraryPage(model: .init())
}

#Preview("LibraryPage - With Books") {
  LibraryPage(model: .mock)
}
