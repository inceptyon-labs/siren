import API
import Models
import SirenKit
import SwiftUI

/// Home's recommendations, worked out on the device from Audible's catalog, so they cost nothing:
/// - Because you liked: books Audible lists as similar to the ones you liked or finished, ranked
///   by how many of those point at the same book × its rating × log(how many rated it), leaving
///   out what's already in the library, requested, or marked as read.
/// - Highly rated in your library: books you have but haven't started, rated 4.5 or more.
/// - Coming soon: books not out yet in series you've been listening to.
///
/// These are Pro. Without it only the first is worked out, for Home's locked shelf.
@MainActor @Observable
final class SirenRecommendations {
  static let shared = SirenRecommendations()

  /// The liked or finished book the shelf is named after, and Audible's picks for it.
  private(set) var seedTitle: String?
  private(set) var picks: [AudibleProduct] = []
  private(set) var unstarted: [SirenBook] = []
  private(set) var upcoming: [Upcoming] = []

  struct Upcoming: Identifiable {
    let series: String
    let book: AudibleSeriesList.Book
    var id: String { book.id }
  }

  private struct Key: Equatable {
    let serverID: String?
    let libraryID: String?
    let isPro: Bool
  }

  @ObservationIgnored private var loadedKey: Key?
  /// Whose library the shelves on screen came from.
  @ObservationIgnored private var shownKey: Key?
  @ObservationIgnored private var loadedAt: Date?
  @ObservationIgnored private var running: Task<Void, Never>?

  /// Seeds asked about: Audible gets one request per seed, so this bounds a first load.
  private static let seedLimit = 10
  private static let shelfSize = 12
  /// Series asked about for Coming Soon, the ones listened to most recently.
  private static let seriesLimit = 8

  private init() {}

  private static var currentKey: Key {
    Key(
      serverID: Audiobookshelf.shared.authentication.server?.id,
      libraryID: Audiobookshelf.shared.libraries.current?.id,
      isPro: SirenPro.shared.isUnlocked
    )
  }

  /// Works them out again when the profile, library or Pro changed, an hour has passed, or `force`.
  func refresh(force: Bool = false) async {
    // Another profile's books go at once, before waiting on anything.
    clearIfStale()
    if let running { await running.value }
    clearIfStale()
    let key = Self.currentKey
    if key == loadedKey, !force, let loadedAt, Date().timeIntervalSince(loadedAt) < 3600 {
      return
    }
    // Another caller started one while this waited.
    if let running {
      await running.value
      return
    }
    let task = Task {
      await self.load(key)
      self.running = nil
    }
    running = task
    await task.value
  }

  private func clearIfStale() {
    guard let shownKey, shownKey != Self.currentKey else { return }
    self.shownKey = nil
    // Coming back to this library has to load it again.
    loadedKey = nil
    loadedAt = nil
    seedTitle = nil
    picks = []
    unstarted = []
    upcoming = []
  }

  private func load(_ key: Key) async {
    guard let libraryID = key.libraryID,
      let library = try? await Audiobookshelf.shared.books.fetch(libraryID: libraryID).results,
      Self.currentKey == key
    else { return }

    // From the server, not the local store: Home may not have synced it yet.
    guard let progress = try? await MyProgress.books() else { return }
    let liked = (try? await Likes.playlist())?.items.map(\.libraryItemID) ?? []
    await SirenReadMarks.shared.load()
    guard Self.currentKey == key else { return }

    await loadPicks(library: library, progress: progress, liked: liked, key: key)
    if key.isPro {
      await loadUnstarted(library: library, progress: progress, key: key)
      await loadUpcoming(library: library, progress: progress, key: key)
    }
    guard Self.currentKey == key else { return }
    loadedKey = key
    loadedAt = Date()
  }

  // MARK: Because you liked

  private func loadPicks(library: [Book], progress: [User.MediaProgress], liked: [String], key: Key) async {
    let byID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    // Likes first, newest first, then finished books, most recently finished first.
    let finished = progress.filter(\.isFinished)
      .sorted { ($0.finishedAt ?? $0.lastUpdate) > ($1.finishedAt ?? $1.lastUpdate) }
      .map(\.libraryItemId)
    var seen = Set<String>()
    let seeds = (liked.reversed() + finished)
      .filter { seen.insert($0).inserted }
      .compactMap { byID[$0] }
      .filter { $0.media.metadata.asin?.isEmpty == false }
      .prefix(Self.seedLimit)

    var similar: [(seed: Book, products: [AudibleProduct])] = []
    for seed in seeds {
      guard let asin = seed.media.metadata.asin,
        let products = await AudibleSimilar.shared.products(like: asin)
      else { continue }
      guard Self.currentKey == key else { return }
      similar.append((seed, products))
    }

    let ownedASINs = Set(library.compactMap(\.media.metadata.asin))
    let ownedTitles = Set(library.map { SirenText.matchKey($0.title) })
    // Failed and canceled requests can be made again, so those books stay in.
    func isNew(_ product: AudibleProduct) -> Bool {
      !ownedASINs.contains(product.asin) && SirenRequests.shared.liveRequest(asin: product.asin) == nil
        && !ownedTitles.contains(SirenText.matchKey(product.title))
        && !SirenReadMarks.shared.isRead(SirenBook(audible: product).readKey)
    }

    // How many seeds point at each book.
    var votes: [String: Int] = [:]
    for entry in similar {
      for asin in Set(entry.products.map(\.asin)) { votes[asin, default: 0] += 1 }
    }
    func score(_ product: AudibleProduct) -> Double {
      guard let rating = product.rating, rating.count > 1 else { return 0 }
      return Double(votes[product.asin] ?? 1) * rating.average * log(Double(rating.count))
    }

    // The newest seed with enough new books to fill a shelf names it.
    for entry in similar {
      let ranked = entry.products.filter(isNew)
        .map { ($0, score($0)) }
        .filter { $0.1 > 0 }
        .sorted { $0.1 > $1.1 }
        .map(\.0)
      if ranked.count >= 3 {
        seedTitle = entry.seed.title
        picks = Array(ranked.prefix(Self.shelfSize))
        shownKey = key
        return
      }
    }
    seedTitle = nil
    picks = []
    shownKey = key
  }

  // MARK: Highly rated in your library

  private func loadUnstarted(library: [Book], progress: [User.MediaProgress], key: Key) async {
    let touched = Set(progress.filter { $0.isFinished || $0.progress > 0 }.map(\.libraryItemId))
    let candidates = library.filter { !touched.contains($0.id) && $0.media.metadata.asin?.isEmpty == false }
    await AudibleRatings.shared.load(candidates.compactMap(\.media.metadata.asin))
    guard Self.currentKey == key else { return }
    let rated: [(book: SirenBook, score: Double)] = candidates.compactMap { item in
      guard let rating = AudibleRatings.shared.rating(for: item.media.metadata.asin),
        (rating.average * 10).rounded() / 10 >= 4.5, rating.count > 1
      else { return nil }
      var book = SirenBook(book: item)
      book.apply(rating)
      return (book, rating.average * log(Double(rating.count)))
    }
    shownKey = key
    unstarted = rated.sorted { $0.score > $1.score }.prefix(Self.shelfSize).map(\.book)
  }

  // MARK: Coming soon

  private func loadUpcoming(library: [Book], progress: [User.MediaProgress], key: Key) async {
    let byID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    // One book per series, from the series listened to most recently.
    var seen = Set<String>()
    var anchors: [(asin: String, series: String)] = []
    for item in progress.sorted(by: { $0.lastUpdate > $1.lastUpdate }) {
      guard let book = byID[item.libraryItemId], let asin = book.media.metadata.asin, !asin.isEmpty,
        let series = Self.firstSeries(book.media.metadata.seriesName),
        seen.insert(SirenText.matchKey(series)).inserted
      else { continue }
      anchors.append((asin, series))
      if anchors.count == Self.seriesLimit { break }
    }

    let ownedASINs = Set(library.compactMap(\.media.metadata.asin))
    let ownedTitles = Set(library.map { SirenText.matchKey($0.title) })
    var found: [String: Upcoming] = [:]
    for anchor in anchors {
      guard let list = await AudibleSeries.shared.series(ofBook: anchor.asin, named: anchor.series) else { continue }
      guard Self.currentKey == key else { return }
      for member in list.books where member.isUpcoming {
        guard !ownedASINs.contains(member.product.asin),
          !ownedTitles.contains(SirenText.matchKey(member.product.title))
        else { continue }
        found[member.id] = Upcoming(series: anchor.series, book: member)
      }
    }
    shownKey = key
    upcoming = found.values
      .sorted {
        ($0.book.releaseDate ?? .distantFuture, $0.book.product.title)
          < ($1.book.releaseDate ?? .distantFuture, $1.book.product.title)
      }
      .prefix(Self.shelfSize)
      .map { $0 }
  }

  /// The first series in Audiobookshelf's "Name #1, Other #2", without its number.
  private static func firstSeries(_ seriesName: String?) -> String? {
    guard let seriesName else { return nil }
    let name = (seriesName.components(separatedBy: " #").first ?? seriesName)
      .trimmingCharacters(in: .whitespaces)
    return name.isEmpty ? nil : name
  }
}

/// Home's "Because you liked" shelf. Tapping a book offers to request it through ReadMeABook. One
/// marked as read stays, in color, until the shelf is worked out again, so the mark can be undone.
struct SirenBecauseYouLikedShelf: View {
  var onConnect: () -> Void
  @State private var recommendations = SirenRecommendations.shared
  @State private var requests = SirenRequests.shared
  @State private var marks = SirenReadMarks.shared
  @State private var selected: AudibleProduct?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let seed = recommendations.seedTitle, !recommendations.picks.isEmpty {
        SirenHomeSection(title: "Because you liked \(seed)") {
          ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
              ForEach(recommendations.picks) { product in
                let book = marks.applied(to: SirenBook(audible: product))
                Button {
                  selected = product
                } label: {
                  SirenRatedCard(
                    book: book,
                    caption: requests.liveRequest(asin: product.asin) != nil
                      ? "Requested" : book.isFinished ? "Read" : nil
                  )
                }
                .buttonStyle(.plain)
                .sirenReadCardMenu(book.readKey)
              }
            }
          }
          .scrollClipDisabled()
        }
      }
    }
    .sirenRequestDialog(for: $selected, onConnect: onConnect)
  }
}

/// "Because you liked" without Pro: the first three picks, and what gets the rest.
struct SirenLockedPicksShelf: View {
  var onUnlock: () -> Void
  @State private var recommendations = SirenRecommendations.shared

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let seed = recommendations.seedTitle, !recommendations.picks.isEmpty {
        SirenHomeSection(title: "Because you liked \(seed)") {
          Button(action: onUnlock) {
            VStack(alignment: .leading, spacing: 14) {
              HStack(alignment: .top, spacing: 12) {
                ForEach(recommendations.picks.prefix(3)) { product in
                  VStack(alignment: .leading, spacing: 6) {
                    RevealCover(book: SirenBook(audible: product), progress: 0)
                      .accessibilityHidden(true)
                    Text(product.title)
                      .font(SirenType.bookTitle(.footnote))
                      .foregroundStyle(SirenTheme.ink)
                      .multilineTextAlignment(.leading)
                      .lineLimit(2, reservesSpace: true)
                  }
                  .frame(maxWidth: .infinity, alignment: .leading)
                }
              }
              HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                  .accessibilityHidden(true)
                Text("See all your picks with Siren Pro")
                  .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                  .accessibilityHidden(true)
              }
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(SirenTheme.tint)
            }
            .padding(14)
            .background(SirenTheme.raised, in: RoundedRectangle(cornerRadius: SirenTheme.rowRadius, style: .continuous))
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .frame(maxWidth: 460)
          .accessibilityElement(children: .combine)
        }
      }
    }
  }
}

/// Home's shelf of books not out yet in series you've been listening to. Requesting one now
/// has ReadMeABook fetch it on release day.
struct SirenComingSoonShelf: View {
  var onConnect: () -> Void
  @State private var recommendations = SirenRecommendations.shared
  @State private var requests = SirenRequests.shared
  @State private var selected: AudibleSeriesList.Book?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !recommendations.upcoming.isEmpty {
        SirenHomeSection(title: "Coming Soon in Your Series") {
          ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
              ForEach(recommendations.upcoming) { upcoming in
                Button {
                  selected = upcoming.book
                } label: {
                  SirenRatedCard(book: SirenBook(audible: upcoming.book.product), caption: caption(upcoming.book))
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text(upcoming.series))
              }
            }
          }
          .scrollClipDisabled()
        }
      }
    }
    .sirenRequestDialog(
      for: Binding(get: { selected?.product }, set: { if $0 == nil { selected = nil } }),
      releaseDate: selected?.releaseDate,
      onConnect: onConnect
    )
  }

  private func caption(_ book: AudibleSeriesList.Book) -> String? {
    let out = book.outLabel
    guard requests.liveRequest(asin: book.product.asin) != nil else { return out }
    return out.map { String(localized: "Requested · \($0)") } ?? String(localized: "Requested")
  }
}

/// Home's shelf of unstarted books in the library that Audible's listeners rate highly.
struct SirenHighlyRatedShelf: View {
  var onOpen: (SirenBook) -> Void
  @State private var recommendations = SirenRecommendations.shared

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !recommendations.unstarted.isEmpty {
        SirenHomeSection(title: "Highly Rated in Your Library") {
          ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
              ForEach(recommendations.unstarted) { book in
                Button {
                  onOpen(book)
                } label: {
                  SirenRatedCard(book: book)
                }
                .buttonStyle(.plain)
              }
            }
          }
          .scrollClipDisabled()
        }
      }
    }
  }
}

/// A cover, its title, and Audible's rating (or a caption in its place).
struct SirenRatedCard: View {
  let book: SirenBook
  var caption: String?
  var side: CGFloat = 120

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      RevealCover(book: book)
        .frame(width: side, height: side)
      Text(book.title)
        .font(SirenType.bookTitle(.footnote))
        .foregroundStyle(SirenTheme.ink)
        .multilineTextAlignment(.leading)
        .lineLimit(2, reservesSpace: true)
      if let caption {
        Text(caption)
          .font(.caption.weight(.semibold))
          .foregroundStyle(SirenTheme.secondary)
      } else if book.rating > 0 {
        StarRating(rating: book.rating, count: book.ratingCount, compact: true)
      }
    }
    .frame(width: side, alignment: .leading)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}
