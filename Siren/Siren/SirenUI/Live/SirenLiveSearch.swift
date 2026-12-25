import SirenKit
import SwiftUI

/// Search bound to upstream's `SearchViewModel`: books first, then series, authors, narrators,
/// genres and tags.
struct SirenLiveSearch: View {
  /// The popular book this was opened to find, in the Request scope; nil for the Search tab.
  private let finding: PopularBooks.Entry?
  @StateObject private var model: SearchView.Model
  @State private var requests = SirenRequests.shared
  @State private var profiles = SirenProfiles.shared
  @State private var pickedScope: Scope
  @State private var catalog: [ReadMeABook.SearchResult] = []
  @State private var catalogPage = 1
  /// The query the results on screen came from; More Results pages that one.
  @State private var catalogQuery = ""
  /// Bumped by every new search, so a page that loads after one is dropped.
  @State private var catalogGeneration = 0
  @State private var catalogHasMore = false
  @State private var isSearchingCatalog = false
  @State private var catalogError: String?

  private enum Scope: Hashable {
    case library, request
  }

  init(finding: PopularBooks.Entry? = nil) {
    self.finding = finding
    _pickedScope = State(initialValue: finding == nil ? .library : .request)
    _model = StateObject(
      wrappedValue: {
        let model = SearchViewModel()
        model.searchText = finding?.searchText ?? ""
        return model
      }()
    )
  }

  /// Requests are off in a kids profile, whatever was picked before it became one.
  private var scope: Scope { profiles.isKidsActive ? .library : pickedScope }

  var body: some View {
    List {
      if !profiles.isKidsActive {
        Section {
          Picker("Search in", selection: $pickedScope) {
            Text("In Library").tag(Scope.library)
            Text("Request").tag(Scope.request)
          }
          .pickerStyle(.segmented)
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)
        }
      }
      // Not on a kids profile: the lists are for all ages.
      if model.searchText.isEmpty, !profiles.isKidsActive, finding == nil {
        Section {
          NavigationLink(value: SirenRoute.popular) {
            Label("Popular Audiobooks", systemImage: "chart.bar")
              .foregroundStyle(SirenTheme.ink)
          }
          .listRowBackground(SirenTheme.raised)
        }
      }
      if scope == .request {
        requestResults
      } else {
        libraryResults
      }
    }
    .listStyle(.insetGrouped)
    .listSectionSpacing(.compact)
    .contentMargins(.top, finding == nil ? nil : 12, for: .scrollContent)
    .scrollContentBackground(.hidden)
    .background(SirenTheme.ground)
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle("Search")
    // On iPhone, the automatic placement hides the field until you pull down. iPad's is in the top bar.
    .searchable(
      text: $model.searchText,
      placement: UIDevice.current.userInterfaceIdiom == .phone
        ? .navigationBarDrawer(displayMode: .always) : .automatic,
      prompt: scope == .request ? "Title or author" : "Books, authors, series"
    )
    .onChange(of: scope) { _, scope in
      if scope == .library { model.onSearchChanged(model.searchText) }
    }
    .onChange(of: model.searchText) { _, text in
      if scope == .library { model.onSearchChanged(text) }
      // The results on screen are for the old text until the new search lands.
      catalogHasMore = false
    }
    .task(id: CatalogQuery(text: model.searchText, scope: scope)) { await searchCatalog() }
    .task(id: model.books.map(\.id)) { await AudibleRatings.shared.load(model.books.compactMap(\.asin)) }
    .task(id: scope) { if scope == .request { await SirenReadMarks.shared.load() } }
    .onAppear { requests.sync() }
    .overlay {
      if scope == .request {
        requestOverlay
      } else if model.isLoading, isEmpty {
        ProgressView()
      } else if !model.searchText.isEmpty, isEmpty {
        ContentUnavailableView.search(text: model.searchText)
      }
    }
  }

  private struct CatalogQuery: Hashable {
    let text: String
    let scope: Scope
  }

  @ViewBuilder private var requestResults: some View {
    if !catalog.isEmpty || catalogHasMore {
      Section {
        ForEach(catalog) { result in
          SirenRequestResultRow(result: result) {
            if let finding { await PopularBooks.shared.match(finding, asin: result.asin) }
          }
          .listRowBackground(SirenTheme.raised)
        }
        if catalogHasMore {
          Button("More Results") { Task { await loadMoreCatalog() } }
            .disabled(isSearchingCatalog)
            .listRowBackground(SirenTheme.raised)
        }
      } footer: {
        Text(
          "Requests go to ReadMeABook. Home shows how each one is going. Press and hold a book you've already read to mark it."
        )
      }
    }
  }

  @ViewBuilder private var requestOverlay: some View {
    if !requests.isConnected {
      ContentUnavailableView {
        Label("Request Books", systemImage: "tray.and.arrow.down")
      } description: {
        Text("Connect ReadMeABook to search the Audible catalog and request books you don't have.")
      } actions: {
        NavigationLink("Connect ReadMeABook", value: SirenRoute.requests)
      }
    } else if let catalogError, catalog.isEmpty {
      ContentUnavailableView("Search Failed", systemImage: "exclamationmark.triangle", description: Text(catalogError))
    } else if isSearchingCatalog, catalog.isEmpty, !catalogHasMore {
      ProgressView()
    } else if model.searchText.trimmingCharacters(in: .whitespaces).isEmpty {
      ContentUnavailableView(
        "Find a Book",
        systemImage: "magnifyingglass",
        description: Text("Search the Audible catalog. Books you don't have can be requested.")
      )
    } else if catalog.isEmpty, !catalogHasMore {
      ContentUnavailableView.search(text: model.searchText)
    }
  }

  private func searchCatalog() async {
    catalogGeneration += 1
    let query = model.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard scope == .request, let client = requests.client, !query.isEmpty else {
      catalog = []
      catalogHasMore = false
      return
    }
    // Typing pauses before searching; a new keystroke cancels this task.
    try? await Task.sleep(for: .milliseconds(400))
    guard !Task.isCancelled else { return }
    isSearchingCatalog = true
    defer { isSearchingCatalog = false }
    do {
      // ReadMeABook's language filter can empty a page that has more after it: skip ahead a few.
      var page = try await client.search(query)
      while page.results.isEmpty, page.hasMore, page.page < 5, !Task.isCancelled {
        page = try await client.search(query, page: page.page + 1)
      }
      guard !Task.isCancelled else { return }
      catalog = page.results
      catalogQuery = query
      catalogPage = page.page
      catalogHasMore = page.hasMore
      catalogError = nil
    } catch is CancellationError {
    } catch {
      guard !Task.isCancelled else { return }
      catalog = []
      catalogError = error.localizedDescription
    }
  }

  private func loadMoreCatalog() async {
    let query = catalogQuery
    let generation = catalogGeneration
    guard let client = requests.client, !query.isEmpty,
      model.searchText.trimmingCharacters(in: .whitespacesAndNewlines) == query
    else { return }
    isSearchingCatalog = true
    defer { isSearchingCatalog = false }
    guard let page = try? await client.search(query, page: catalogPage + 1),
      // Still the same search: the text may have changed while this page loaded.
      generation == catalogGeneration, scope == .request,
      model.searchText.trimmingCharacters(in: .whitespacesAndNewlines) == query
    else { return }
    let known = Set(catalog.map(\.asin))
    catalog += page.results.filter { !known.contains($0.asin) }
    catalogPage = page.page
    catalogHasMore = page.hasMore
  }

  @ViewBuilder private var libraryResults: some View {
    if !model.books.isEmpty {
      Section("Books") {
        ForEach(model.books, id: \.id) { card in
          NavigationLink(value: NavigationDestination.book(id: card.id)) {
            SirenSearchBookRow(book: Self.book(card))
          }
          .listRowBackground(SirenTheme.raised)
        }
      }
    }
    if !model.series.isEmpty {
      Section("Series") {
        ForEach(model.series, id: \.id) { series in
          link(series.title, systemImage: "square.stack", to: .series(id: series.id, name: series.title))
        }
      }
    }
    if !model.authors.isEmpty {
      Section("Authors") {
        ForEach(model.authors, id: \.id) { author in
          link(author.name, systemImage: "person", to: .author(id: author.id, name: author.name))
        }
      }
    }
    if !model.narrators.isEmpty {
      Section("Narrators") {
        ForEach(model.narrators, id: \.self) { name in
          link(name, systemImage: "mic", to: .narrator(name: name))
        }
      }
    }
    if !model.genres.isEmpty {
      Section("Genres") {
        ForEach(model.genres, id: \.self) { name in
          link(name, systemImage: "theatermasks", to: .genre(name: name))
        }
      }
    }
    if !model.tags.isEmpty {
      Section("Tags") {
        ForEach(model.tags, id: \.self) { name in
          link(name, systemImage: "tag", to: .tag(name: name))
        }
      }
    }
  }

  private static func book(_ card: BookCard.Model) -> SirenBook {
    var book = SirenBook(card: card)
    book.apply(AudibleRatings.shared.rating(for: card.asin))
    return book
  }

  private var isEmpty: Bool {
    model.books.isEmpty && model.series.isEmpty && model.authors.isEmpty && model.narrators.isEmpty
      && model.genres.isEmpty && model.tags.isEmpty
  }

  private func link(_ title: String, systemImage: String, to destination: NavigationDestination) -> some View {
    NavigationLink(value: destination) {
      Label(title, systemImage: systemImage)
        .foregroundStyle(SirenTheme.ink)
    }
    .listRowBackground(SirenTheme.raised)
  }
}

private struct SirenSearchBookRow: View {
  let book: SirenBook

  var body: some View {
    HStack(spacing: 12) {
      RevealCover(book: book, cornerRadius: 4, shadow: false)
        .frame(width: 52, height: 52)
      VStack(alignment: .leading, spacing: 2) {
        Text(book.title)
          .font(SirenType.bookTitle(.headline))
          .foregroundStyle(SirenTheme.ink)
          .lineLimit(2)
        if !book.author.isEmpty {
          Text(book.author)
            .font(.subheadline)
            .foregroundStyle(SirenTheme.secondary)
            .lineLimit(1)
        }
        if book.rating > 0 || book.isStarted {
          HStack(spacing: 8) {
            if book.rating > 0 {
              StarRating(rating: book.rating, count: book.ratingCount, compact: true)
            }
            if book.isFinished {
              Text("Finished").font(.caption).foregroundStyle(SirenTheme.secondary)
            } else if book.isStarted {
              Text("\(Int((book.progress * 100).rounded()))% listened")
                .font(.caption.weight(.semibold))
                .foregroundStyle(SirenTheme.tint)
                .monospacedDigit()
            }
          }
        }
      }
    }
    .padding(.vertical, 2)
  }
}
