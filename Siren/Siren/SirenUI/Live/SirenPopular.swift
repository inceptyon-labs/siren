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
          Text("Top audiobooks on Apple Books, \(countryName(chart.country)). Ratings are from Audible.")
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
    private var byASIN: [String: String] = [:]
    private var byTitle: [String: [(author: String, id: String)]] = [:]

    init(_ books: [Book]) {
      for book in books {
        if let asin = book.media.metadata.asin, !asin.isEmpty { byASIN[asin] = book.id }
        byTitle[SirenText.matchKey(book.title), default: []]
          .append((SirenText.matchKey(book.authorName ?? ""), book.id))
      }
    }

    func id(asin: String?, title: String, author: String) -> String? {
      if let asin, let id = byASIN[asin] { return id }
      // The surname: libraries write initials and co-authors their own way.
      let surname = SirenText.matchKey(author.components(separatedBy: ",").first ?? author)
        .split(separator: " ").last.map(String.init)
      return byTitle[SirenText.matchKey(title)]?
        .first { book in surname.map { book.author.split(separator: " ").map(String.init).contains($0) } ?? false }?
        .id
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
  @State private var isRequesting = false
  @ScaledMetric(relativeTo: .headline) private var rankWidth: CGFloat = 26

  private var product: AudibleProduct? { popular.products[entry.id] }

  private var book: SirenBook {
    product.map(SirenBook.init(audible:))
      ?? SirenBook(id: entry.id, title: entry.title, author: entry.author, coverURL: nil)
  }

  /// By Audible's title or Apple's: the library may use either.
  private var ownedID: String? {
    product.flatMap { owned?.id(asin: $0.asin, title: $0.title, author: $0.author) }
      ?? owned?.id(asin: nil, title: entry.title, author: entry.author)
  }

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Text(rank, format: .number)
        .font(.headline)
        .foregroundStyle(SirenTheme.secondary)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(width: rankWidth)
      RevealCover(book: book, progress: 0, cornerRadius: 4, shadow: false)
        .frame(width: 56, height: 56)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text(book.title)
          .font(SirenType.bookTitle(.body))
          .foregroundStyle(SirenTheme.ink)
        Text(book.author)
          .font(.subheadline)
          .foregroundStyle(SirenTheme.secondary)
        if book.rating > 0 {
          StarRating(rating: book.rating, count: book.ratingCount)
            .padding(.top, 2)
        }
        control
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.vertical, 6)
    .task { await popular.match(entry) }
  }

  @ViewBuilder private var control: some View {
    if let ownedID {
      Button("In Library") { SirenRouter.shared.push(NavigationDestination.book(id: ownedID)) }
        .buttonStyle(RequestSearchCapsuleStyle(filled: false))
        .accessibilityLabel("Open \(book.title) in your library")
    } else if let product, owned != nil, requests.isConnected {
      if let request = requests.liveRequest(asin: product.asin) {
        SirenRequestStatus(request.status.label(progress: request.progress, releaseDate: request.releaseDate))
          .padding(.top, 6)
      } else {
        Button {
          Task { await request(product) }
        } label: {
          if isRequesting {
            ProgressView()
          } else {
            Text("Request")
          }
        }
        .buttonStyle(RequestSearchCapsuleStyle(filled: true))
        .disabled(isRequesting)
        .accessibilityLabel("Request \(book.title)")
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
