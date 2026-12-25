import API
import Models
import SirenKit
import SwiftUI

/// The most popular audiobooks right now, overall or by genre: Apple Books' lists with Audible's
/// ratings. A book you don't have can be requested once ReadMeABook is connected.
struct SirenPopularView: View {
  @ObservedObject private var libraries = Audiobookshelf.shared.libraries
  @State private var requests = SirenRequests.shared
  @State private var genre: PopularBooks.Genre?
  @State private var chart: PopularBooks.Chart?
  @State private var error: String?
  /// Nil until the library has been checked, so a book you have never offers Request first.
  @State private var owned: Owned?

  var body: some View {
    List {
      Section {
        Picker("Genre", selection: $genre) {
          Text("All").tag(PopularBooks.Genre?.none)
          ForEach(PopularBooks.Genre.allCases) { Text($0.label).tag(PopularBooks.Genre?.some($0)) }
        }
        .listRowBackground(SirenTheme.raised)
        if !requests.isConnected {
          NavigationLink(value: SirenRoute.requests) {
            Label("Connect ReadMeABook to request these", systemImage: "tray.and.arrow.down")
              .foregroundStyle(SirenTheme.ink)
          }
          .listRowBackground(SirenTheme.raised)
        }
      }
      if let chart {
        Section {
          ForEach(Array(chart.entries.enumerated()), id: \.element.id) { index, entry in
            SirenPopularRow(rank: index + 1, entry: entry, owned: owned)
              .listRowBackground(SirenTheme.raised)
          }
        } footer: {
          Text(
            "Top audiobooks on Apple Books, \(countryName(chart.country)). Ratings are from Audible. Press and hold a book you've already read to mark it."
          )
        }
      }
    }
    .listStyle(.insetGrouped)
    .listSectionSpacing(.compact)
    .scrollContentBackground(.hidden)
    .background(SirenTheme.ground)
    .navigationTitle("Popular Audiobooks")
    .navigationBarTitleDisplayMode(.inline)
    .overlay {
      if chart == nil {
        if let error {
          ContentUnavailableView {
            Label("Couldn't Load the List", systemImage: "exclamationmark.triangle")
          } description: {
            Text(error)
          } actions: {
            Button("Try Again") { Task { await load() } }
          }
        } else {
          ProgressView()
        }
      }
    }
    .task(id: genre) {
      chart = nil
      await load()
    }
    .task(id: libraries.current?.id) { await loadOwned() }
    .task { await requests.refresh() }
    .task(id: libraries.current?.id) { await SirenReadMarks.shared.load() }
    .refreshable {
      await load(force: true)
      await loadOwned()
      await requests.refresh()
    }
  }

  private func countryName(_ code: String) -> String {
    Locale.current.localizedString(forRegionCode: code) ?? code
  }

  private func load(force: Bool = false) async {
    let genre = genre
    error = nil
    do {
      let loaded = try await PopularBooks.shared.chart(genre, force: force)
      guard genre == self.genre else { return }
      chart = loaded
    } catch {
      // Another genre was picked, or the screen closed.
      guard genre == self.genre, !Task.isCancelled else { return }
      self.error = error.localizedDescription
    }
  }

  private func loadOwned() async {
    guard let libraryID = libraries.current?.id else { return }
    do {
      owned = Owned(try await Audiobookshelf.shared.books.fetch(libraryID: libraryID).results)
    } catch {
      // Requests still work without it: ReadMeABook refuses books the library has.
      if owned == nil, !Task.isCancelled { owned = Owned([]) }
    }
  }

  /// The library's books, to find a listed one by ASIN, then by title and author.
  struct Owned {
    struct Item {
      let id: String
      /// 0...1 of the book heard.
      let progress: Double
    }

    private var byASIN: [String: Item] = [:]
    private var byTitle: [String: [(author: String, item: Item)]] = [:]

    init(_ books: [Book]) {
      for book in books {
        let item = Item(id: book.id, progress: MediaProgress.progress(for: book.id))
        if let asin = book.media.metadata.asin, !asin.isEmpty { byASIN[asin] = item }
        byTitle[SirenText.matchKey(book.title), default: []]
          .append((SirenText.matchKey(book.authorName ?? ""), item))
      }
    }

    func item(asin: String?, title: String, author: String) -> Item? {
      if let asin, let item = byASIN[asin] { return item }
      // The surname: libraries write initials and co-authors their own way.
      let surname = SirenText.matchKey(author.components(separatedBy: ",").first ?? author)
        .split(separator: " ").last.map(String.init)
      return byTitle[SirenText.matchKey(title)]?
        .first { book in surname.map { book.author.split(separator: " ").map(String.init).contains($0) } ?? false }?
        .item
    }
  }
}

/// One book: its place, cover, Audible rating, and where it stands with you.
private struct SirenPopularRow: View {
  let rank: Int
  let entry: PopularBooks.Entry
  let owned: SirenPopularView.Owned?

  @State private var popular = PopularBooks.shared
  @State private var requests = SirenRequests.shared
  @State private var marks = SirenReadMarks.shared
  @State private var isRequesting = false
  /// Whether Audible answered about this book; nil until it has been asked.
  @State private var wasAnswered: Bool?

  private var product: AudibleProduct? { popular.products[entry.id] }

  /// Inked in as far as you've listened, or all the way if you marked it as read.
  private var book: SirenBook {
    var book =
      product.map(SirenBook.init(audible:))
      ?? SirenBook(id: entry.id, title: entry.title, author: entry.author, coverURL: nil)
    book.progress = isRead ? 1 : ownedItem?.progress ?? 0
    return book
  }

  /// By both titles, so the mark holds whichever one another list uses.
  private var readKey: SirenReadKey {
    var key = SirenReadKey(asin: product?.asin, titles: [.init(entry.title, author: entry.author)])
    if let product { key.titles.append(.init(product.title, author: product.author)) }
    return key
  }

  private var isRead: Bool { marks.isRead(readKey) }

  /// By Audible's title or Apple's: the library may use either.
  private var ownedItem: SirenPopularView.Owned.Item? {
    product.flatMap { owned?.item(asin: $0.asin, title: $0.title, author: $0.author) }
      ?? owned?.item(asin: nil, title: entry.title, author: entry.author)
  }

  var body: some View {
    let book = book
    SirenRequestableRow(rank: rank, book: book, byline: book.author) {
      if book.rating > 0 {
        StarRating(rating: book.rating, count: book.ratingCount)
      } else if product == nil, wasAnswered == true, !isRead {
        Text("No exact match")
          .font(.footnote)
          .foregroundStyle(SirenTheme.secondary)
      }
    } control: {
      control
    }
    .sirenReadMenu(readKey, canMark: ownedItem == nil)
    .task {
      let answered = await popular.match(entry)
      if !Task.isCancelled { wasAnswered = answered }
    }
  }

  @ViewBuilder private var control: some View {
    if let ownedItem {
      SirenInLibraryButton(title: book.title) {
        SirenRouter.shared.push(NavigationDestination.book(id: ownedItem.id))
      }
    } else if requests.isConnected, let request = product.flatMap({ requests.liveRequest(asin: $0.asin) }) {
      SirenRequestStatus(request.status.label(progress: request.progress, releaseDate: request.releaseDate))
    } else if isRead {
      SirenReadStatus()
    } else if owned != nil, requests.isConnected {
      if let product {
        SirenRequestButton(title: book.title, isRequesting: isRequesting) {
          Task { await request(product) }
        }
      } else if wasAnswered != nil {
        // Audible lists it under another title or not at all, or couldn't be reached.
        Button("Find") { SirenRouter.shared.push(SirenRoute.findPopular(entry)) }
          .buttonStyle(SirenRowCapsuleStyle())
          .accessibilityLabel("Find \(book.title) to request")
      }
    }
  }

  private func request(_ product: AudibleProduct) async {
    isRequesting = true
    defer { isRequesting = false }
    do {
      try await requests.request(product)
    } catch let failure as ReadMeABook.Failure where failure.status == 409 {
      Toast(message: failure.localizedDescription).show()
      await requests.refresh()
    } catch {
      Toast(error: error.localizedDescription).show()
    }
  }
}

extension PopularBooks.Genre {
  fileprivate var label: LocalizedStringKey {
    switch self {
    case .fiction: "Fiction"
    case .mysteries: "Mysteries & Thrillers"
    case .sciFiFantasy: "Sci-Fi & Fantasy"
    case .romance: "Romance"
    case .kidsYoungAdult: "Kids & Young Adults"
    case .classics: "Classics"
    case .comedy: "Comedy"
    case .dramaPoetry: "Drama & Poetry"
    case .lightNovels: "Light Novels"
    case .nonfiction: "Nonfiction"
    case .biographies: "Biographies & Memoirs"
    case .history: "History"
    case .business: "Business & Personal Finance"
    case .selfDevelopment: "Self-Development"
    case .science: "Science & Nature"
    case .religion: "Religion & Spirituality"
    case .sports: "Sports & Outdoors"
    case .travel: "Travel & Adventure"
    }
  }
}
