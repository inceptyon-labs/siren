import API
import Logging
import Models
import SirenKit
import SwiftUI

/// Home's AI picks, from the household's Athena: the listener's next books from the library, with
/// a reason each, and books to request. Each answer costs the household an AI request, so it's kept
/// for a day per profile and library, and asked again only then or with New Picks.
@MainActor @Observable
final class SirenAthenaPicks {
  static let shared = SirenAthenaPicks()

  struct Pick: Identifiable {
    let book: SirenBook
    let reason: String
    var id: String { book.id }
  }

  struct Suggestion: Identifiable {
    let product: AudibleProduct
    let reason: String
    var id: String { product.asin }
  }

  private(set) var picks: [Pick] = []
  private(set) var suggestions: [Suggestion] = []
  private(set) var isLoading = false

  private struct Key: Equatable {
    let serverID: String
    let libraryID: String
  }

  private struct Saved: Codable {
    let at: Date
    let answer: Athena.Answer
  }

  @ObservationIgnored private var shownKey: Key?
  @ObservationIgnored private var running: Task<Void, Never>?

  private static let keepFor: TimeInterval = 24 * 3600
  private static let pickCount = 9
  private static let suggestCount = 6
  /// The library sent with each request, at most; a line is about 30 tokens.
  private static let bookLimit = 2000

  private init() {}

  private static var currentKey: Key? {
    guard let server = Audiobookshelf.shared.authentication.server?.id,
      let library = Audiobookshelf.shared.libraries.current?.id
    else { return nil }
    return Key(serverID: server, libraryID: library)
  }

  private static func cacheKey(_ key: Key) -> String { "siren.athena.picks.\(key.serverID).\(key.libraryID)" }

  /// Shows the day's picks, asking Athena when there are none yet, they're a day old, or `force`.
  func refresh(force: Bool = false) async {
    if let running { await running.value }
    guard Athena.saved != nil, let key = Self.currentKey else {
      clear()
      return
    }
    if shownKey != key { clear() }
    let task = Task { await self.load(key, force: force) }
    running = task
    await task.value
    running = nil
  }

  private func clear() {
    shownKey = nil
    picks = []
    suggestions = []
  }

  private func load(_ key: Key, force: Bool) async {
    guard let athena = Athena.saved,
      let library = try? await Audiobookshelf.shared.books.fetch(libraryID: key.libraryID).results,
      Self.currentKey == key
    else { return }

    let cacheKey = Self.cacheKey(key)
    let saved = UserDefaults.standard.data(forKey: cacheKey).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    if !force, let saved, Date().timeIntervalSince(saved.at) < Self.keepFor {
      if shownKey != key { await show(saved.answer, library: library, key: key) }
      return
    }

    isLoading = true
    defer { isLoading = false }
    do {
      let request = await Self.request(library: library)
      let answer = try await athena.books(request)
      guard Self.currentKey == key else { return }
      if let data = try? JSONEncoder().encode(Saved(at: Date(), answer: answer)) {
        UserDefaults.standard.set(data, forKey: cacheKey)
      }
      await show(answer, library: library, key: key)
    } catch {
      AppLogger.general.error("Athena picks failed: \(error.localizedDescription)")
      // Yesterday's picks beat none.
      if shownKey != key, let saved { await show(saved.answer, library: library, key: key) }
    }
  }

  /// The library and this listener's history, as Athena takes them.
  private static func request(library: [Book]) async -> Athena.Request {
    let progress = (try? await MyProgress.books()) ?? []
    let liked = Set((try? await Likes.playlist())?.items.map(\.libraryItemID) ?? [])
    let byID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let progressByID = Dictionary(progress.map { ($0.libraryItemId, $0) }, uniquingKeysWith: { first, _ in first })

    let books = library.prefix(bookLimit).map { book in
      var line = Athena.BookLine(id: book.id, title: book.title)
      let metadata = book.media.metadata
      line.author = metadata.authorName
      line.narrator = metadata.narratorName
      line.series = metadata.seriesName
      line.genres = metadata.genres.map { Array($0.prefix(6)) }
      line.hours = book.duration > 0 ? book.duration / 3600 : nil
      line.year = metadata.publishedYear.flatMap { Int($0.prefix(4)) }
      line.rating = AudibleRatings.shared.rating(for: metadata.asin)?.average
      if let progress = progressByID[book.id] {
        line.status = progress.isFinished ? .finished : progress.progress > 0 ? .listening : .unstarted
      } else {
        line.status = .unstarted
      }
      if liked.contains(book.id) { line.liked = true }
      return line
    }

    func name(_ id: String) -> String? {
      guard let book = byID[id] else { return nil }
      return book.authorName.map { "\(book.title) by \($0)" } ?? book.title
    }
    let recent = progress.sorted { ($0.finishedAt ?? $0.lastUpdate) > ($1.finishedAt ?? $1.lastUpdate) }
    let taste = Athena.Request.Taste(
      liked: liked.compactMap(name).prefix(40).map { $0 },
      finished: recent.filter(\.isFinished).compactMap { name($0.libraryItemId) }.prefix(40).map { $0 },
      listening: recent.filter { !$0.isFinished && $0.progress > 0 }.compactMap { name($0.libraryItemId) }.prefix(15)
        .map { $0 }
    )
    // Kids profiles don't request books.
    let suggest = SirenProfiles.shared.isKidsActive ? 0 : suggestCount
    return Athena.Request(count: pickCount, books: Array(books), taste: taste, suggest: suggest)
  }

  private func show(_ answer: Athena.Answer, library: [Book], key: Key) async {
    let byID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    picks = answer.picks.compactMap { pick in
      byID[pick.id].map { book in
        var siren = SirenBook(book: book)
        siren.apply(AudibleRatings.shared.rating(for: book.media.metadata.asin))
        return Pick(book: siren, reason: pick.reason)
      }
    }
    shownKey = key

    guard !SirenProfiles.shared.isKidsActive else {
      suggestions = []
      return
    }
    let ownedASINs = Set(library.compactMap(\.media.metadata.asin))
    let ownedTitles = Set(library.map { SirenText.matchKey($0.title) })
    var found: [Suggestion] = []
    for suggestion in answer.suggestions {
      guard let product = await AudibleProducts.find(title: suggestion.title, author: suggestion.author),
        Self.currentKey == key
      else { continue }
      guard !ownedASINs.contains(product.asin), !ownedTitles.contains(SirenText.matchKey(product.title)),
        !found.contains(where: { $0.id == product.asin })
      else { continue }
      found.append(Suggestion(product: product, reason: suggestion.reason))
    }
    guard Self.currentKey == key else { return }
    suggestions = found
  }
}

/// Home's "Picks for You": Athena's choices from the library, with why each fits.
struct SirenAthenaPicksShelf: View {
  var onOpen: (SirenBook) -> Void
  @State private var athena = SirenAthenaPicks.shared

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !athena.picks.isEmpty {
        SirenHomeSection(title: "Picks for You") {
          ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
              ForEach(athena.picks) { pick in
                Button {
                  onOpen(pick.book)
                } label: {
                  SirenReasonCard(book: pick.book, reason: pick.reason)
                }
                .buttonStyle(.plain)
              }
            }
          }
          .scrollClipDisabled()
          Button {
            Task { await athena.refresh(force: true) }
          } label: {
            if athena.isLoading {
              ProgressView()
            } else {
              Label("New Picks", systemImage: "sparkles")
            }
          }
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(SirenTheme.tint)
          .disabled(athena.isLoading)
        }
      }
    }
  }
}

/// Home's "Worth Requesting": books Athena suggests that the library doesn't have. Tapping one
/// offers to request it through ReadMeABook.
struct SirenAthenaSuggestionsShelf: View {
  var onConnect: () -> Void
  @State private var athena = SirenAthenaPicks.shared
  @State private var requests = SirenRequests.shared
  @State private var selected: AudibleProduct?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !athena.suggestions.isEmpty {
        SirenHomeSection(title: "Worth Requesting") {
          ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
              ForEach(athena.suggestions) { suggestion in
                Button {
                  selected = suggestion.product
                } label: {
                  SirenReasonCard(
                    book: SirenBook(audible: suggestion.product),
                    reason: suggestion.reason,
                    caption: requests.liveRequest(asin: suggestion.product.asin) != nil ? "Requested" : nil
                  )
                }
                .buttonStyle(.plain)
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

/// A cover, its title, and a short reason it was picked.
struct SirenReasonCard: View {
  let book: SirenBook
  let reason: String
  var caption: String?
  var side: CGFloat = 132

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      RevealCover(book: book, progress: 0)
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
      }
      Text(reason)
        .font(.caption)
        .foregroundStyle(SirenTheme.secondary)
        .multilineTextAlignment(.leading)
        .lineLimit(3, reservesSpace: true)
    }
    .frame(width: side, alignment: .leading)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

/// Book Requests' Athena section: the household's Athena address, for Picks for You.
struct SirenAthenaSettingsSection: View {
  @ObservedObject private var authentication = Audiobookshelf.shared.authentication
  @State private var address = ""
  @State private var connected: URL? = Athena.saved?.url
  @State private var isChecking = false
  @State private var error: String?

  var body: some View {
    Section {
      if let connected {
        LabeledContent("Athena", value: connected.host() ?? connected.absoluteString)
        Button("Remove", role: .destructive) {
          Athena.save(nil)
          self.connected = nil
          Task { await SirenAthenaPicks.shared.refresh() }
        }
      } else {
        TextField("Address", text: $address, prompt: Text("https://athena.example.com"))
          .keyboardType(.URL)
          .textContentType(.URL)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        Button(action: connect) {
          if isChecking {
            ProgressView().frame(maxWidth: .infinity)
          } else {
            Text("Connect").frame(maxWidth: .infinity)
          }
        }
        .disabled(isChecking || parsedURL == nil)
        if let error {
          Label(error, systemImage: "exclamationmark.triangle")
            .foregroundStyle(SirenTheme.ink)
        }
      }
    } header: {
      Text("Picks for You")
    } footer: {
      Text(
        "Athena, your household's AI companion, picks your next books from the library and suggests ones to request. Use an address that works away from home too."
      )
    }
    .listRowBackground(SirenTheme.raised)
    .onAppear {
      if address.isEmpty, let server = authentication.server?.baseURL, let suggested = Athena.suggestedURL(near: server)
      {
        address = suggested.absoluteString
      }
    }
  }

  private var parsedURL: URL? {
    let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmed), url.scheme == "http" || url.scheme == "https", url.host() != nil
    else { return nil }
    return url
  }

  private func connect() {
    guard let url = parsedURL else { return }
    isChecking = true
    error = nil
    Task {
      defer { isChecking = false }
      do {
        let health = try await Athena(url: url).health()
        guard health.service == "athena" else {
          error = String(localized: "That address isn't an Athena.")
          return
        }
        guard health.books == true else {
          error = String(localized: "Athena needs Audiobookshelf and an AI model set up in its settings first.")
          return
        }
        Athena.save(url)
        connected = url
        await SirenAthenaPicks.shared.refresh(force: true)
      } catch {
        self.error = String(localized: "Couldn't reach Athena. \(error.localizedDescription)")
      }
    }
  }
}
