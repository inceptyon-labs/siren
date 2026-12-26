import API
import Logging
import Models
import SirenKit
import SwiftUI

/// Home's AI picks, from the household's Athena: the listener's next books from the library, with
/// a reason each, and books to request. Each answer costs the household an AI request, so it's kept
/// for a day per profile and library, and asked again only then or with New Picks. Each profile
/// decides whether to share with Athena, and kids profiles never do.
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
  /// Athena is connected, but this profile hasn't said whether to share with it, or Athena has
  /// changed AI service since it agreed.
  private(set) var needsPermission = false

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

  private static func cachePrefix(_ serverID: String) -> String { "siren.athena.picks.\(serverID)." }
  private static func cacheKey(_ key: Key) -> String { cachePrefix(key.serverID) + key.libraryID }

  private static func saved(_ key: Key) -> Saved? {
    UserDefaults.standard.data(forKey: cacheKey(key)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
  }

  /// The day's saved answer, or nil once it's a day old.
  private static func freshAnswer(_ key: Key) -> Athena.Answer? {
    saved(key).flatMap { Date().timeIntervalSince($0.at) < keepFor ? $0.answer : nil }
  }

  /// Saves this profile's answer right away. Yes then gets new picks; no stops any request on its
  /// way and deletes the saved picks.
  func share(_ isAllowed: Bool, with athena: Athena, provider: String?, profileID: String) {
    athena.saveSharing(isAllowed, provider: provider, for: profileID)
    needsPermission = false
    if !isAllowed {
      running?.cancel()
      clear()
      let defaults = UserDefaults.standard
      for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.cachePrefix(profileID)) {
        defaults.removeObject(forKey: key)
      }
    }
    Task { await refresh(force: isAllowed) }
  }

  /// Shows the day's picks, asking Athena when there are none yet, they're a day old, or `force`.
  func refresh(force: Bool = false) async {
    if let running { await running.value }
    guard let athena = Athena.saved, let key = Self.currentKey, !SirenProfiles.shared.isKidsActive else {
      clear()
      return
    }
    guard let sharing = athena.sharing(for: key.serverID) else {
      clear()
      needsPermission = true
      return
    }
    guard sharing.isAllowed else {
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
    needsPermission = false
  }

  private func load(_ key: Key, force: Bool) async {
    // The day's picks are already on screen, so there's no need to download the library.
    if !force, shownKey == key, Self.freshAnswer(key) != nil { return }
    guard let athena = Athena.saved,
      let library = try? await Audiobookshelf.shared.books.fetch(libraryID: key.libraryID).results,
      Self.currentKey == key
    else { return }

    if !force, let answer = Self.freshAnswer(key) {
      if shownKey != key { await show(answer, library: library, key: key) }
    } else {
      await ask(athena, library: library, key: key)
    }
  }

  /// Asks Athena for new picks, keeps them for the day and shows them.
  private func ask(_ athena: Athena, library: [Book], key: Key) async {
    isLoading = true
    defer { isLoading = false }
    do {
      let request = await Self.request(library: library)
      guard Self.currentKey == key, !SirenProfiles.shared.isKidsActive else { return }
      let answer = try await athena.books(request, for: key.serverID) {
        Self.currentKey == key && !SirenProfiles.shared.isKidsActive
      }
      // Dropped if they switched profile or said no while it was on its way.
      guard Self.currentKey == key, athena.sharing(for: key.serverID)?.isAllowed == true else { return }
      if let data = try? JSONEncoder().encode(Saved(at: Date(), answer: answer)) {
        UserDefaults.standard.set(data, forKey: Self.cacheKey(key))
      }
      await show(answer, library: library, key: key)
    } catch is Athena.PermissionNeeded {
      guard Self.currentKey == key else { return }
      clear()
      needsPermission = athena.sharing(for: key.serverID) == nil
    } catch {
      AppLogger.general.error("Athena picks failed: \(error.localizedDescription)")
      await showOldPicks(athena, library: library, key: key)
    }
  }

  /// Yesterday's picks beat none, for a profile that still shares.
  private func showOldPicks(_ athena: Athena, library: [Book], key: Key) async {
    guard Self.currentKey == key, athena.sharing(for: key.serverID)?.isAllowed == true, shownKey != key,
      let saved = Self.saved(key)
    else { return }
    await show(saved.answer, library: library, key: key)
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
    return Athena.Request(count: pickCount, books: Array(books), taste: taste, suggest: suggestCount)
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

    let ownedASINs = Set(library.compactMap(\.media.metadata.asin))
    let ownedTitles = Set(library.map { SirenText.matchKey($0.title) })
    await SirenReadMarks.shared.load()
    var found: [Suggestion] = []
    for suggestion in answer.suggestions {
      guard let product = await AudibleProducts.find(title: suggestion.title, author: suggestion.author),
        Self.currentKey == key
      else { continue }
      guard !ownedASINs.contains(product.asin), !ownedTitles.contains(SirenText.matchKey(product.title)),
        !found.contains(where: { $0.id == product.asin }),
        !SirenReadMarks.shared.isRead(SirenBook(audible: product).readKey)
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
  /// The Athena whose sharing is being decided.
  @State private var asking: Athena?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if athena.needsPermission {
        SirenHomeSection(title: "Picks for You") {
          VStack(alignment: .leading, spacing: 12) {
            Text("Athena can pick your next books. First, see what Siren would share with it.")
              .font(.subheadline)
              .foregroundStyle(SirenTheme.ink)
              .fixedSize(horizontal: false, vertical: true)
            Button("Review Sharing") { asking = Athena.saved }
              .buttonStyle(RequestSearchCapsuleStyle(filled: false))
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(16)
          .background(
            SirenTheme.raised,
            in: RoundedRectangle(cornerRadius: SirenTheme.rowRadius, style: .continuous)
          )
        }
      } else if !athena.picks.isEmpty {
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
    .sirenAthenaPermission(for: $asking)
  }
}

/// Home's "Worth Requesting": books Athena suggests that the library doesn't have. Tapping one
/// offers to request it through ReadMeABook.
struct SirenAthenaSuggestionsShelf: View {
  var onConnect: () -> Void
  @State private var athena = SirenAthenaPicks.shared
  @State private var requests = SirenRequests.shared
  @State private var marks = SirenReadMarks.shared
  @State private var selected: AudibleProduct?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !athena.suggestions.isEmpty {
        SirenHomeSection(title: "Worth Requesting") {
          ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
              ForEach(athena.suggestions) { suggestion in
                let book = marks.applied(to: SirenBook(audible: suggestion.product))
                Button {
                  selected = suggestion.product
                } label: {
                  SirenReasonCard(
                    book: book,
                    reason: suggestion.reason,
                    caption: requests.liveRequest(asin: suggestion.product.asin) != nil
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

/// A cover, its title, and a short reason it was picked.
struct SirenReasonCard: View {
  let book: SirenBook
  let reason: String
  var caption: String?
  var side: CGFloat = 132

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

/// The household's Athena address and whether this profile shares with it, for Picks for You.
struct SirenAthenaSettingsView: View {
  @ObservedObject private var authentication = Audiobookshelf.shared.authentication
  @State private var address = ""
  @State private var connected: URL? = Athena.saved?.url
  @State private var isChecking = false
  @State private var error: String?
  @State private var athena = SirenAthenaPicks.shared
  /// The Athena whose sharing is being decided: the saved one, or one about to be.
  @State private var asking: Athena?
  @State private var isSharing = false

  var body: some View {
    Form { settings }
      .scrollContentBackground(.hidden)
      .background(SirenTheme.ground)
      .navigationTitle("Athena")
      .navigationBarTitleDisplayMode(.inline)
  }

  private var settings: some View {
    Section {
      if let connected {
        LabeledContent("Address", value: connected.host() ?? connected.absoluteString)
        Toggle(
          "Share My Listening",
          isOn: Binding(
            get: { isSharing && !athena.needsPermission },
            set: { isOn in
              if isOn { asking = Athena(url: connected) } else { stopSharing(Athena(url: connected)) }
            }
          )
        )
        Button("Remove", role: .destructive) {
          Athena.save(nil)
          self.connected = nil
          isSharing = false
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
        "Athena, your household's AI companion, picks your next books from the library and suggests ones to request. Siren shows you what it would share and asks first, and kids profiles never share. Use an address that works away from home too."
      )
    }
    .listRowBackground(SirenTheme.raised)
    .sirenAthenaPermission(for: $asking) { athena, isAllowed in
      // A new Athena is saved only with a yes.
      if isAllowed, athena.url != Athena.saved?.url { Athena.save(athena.url) }
    } onAnswered: {
      syncSharing()
    }
    .onAppear {
      syncSharing()
      if address.isEmpty, let server = authentication.server?.baseURL, let suggested = Athena.suggestedURL(near: server)
      {
        address = suggested.absoluteString
      }
    }
  }

  private func syncSharing() {
    connected = Athena.saved?.url
    isSharing = authentication.server.flatMap { Athena.saved?.sharing(for: $0.id) }?.isAllowed ?? false
  }

  private func stopSharing(_ athena: Athena) {
    guard let profileID = authentication.server?.id else { return }
    isSharing = false
    self.athena.share(false, with: athena, provider: nil, profileID: profileID)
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
        asking = Athena(url: url)
      } catch {
        self.error = String(localized: "Couldn't reach Athena. \(error.localizedDescription)")
      }
    }
  }
}
