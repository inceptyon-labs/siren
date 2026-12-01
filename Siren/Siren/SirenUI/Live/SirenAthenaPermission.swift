import API
import SirenKit
import SwiftUI

extension View {
  /// Asks whether the current profile shares with `athena`, and saves the answer. `willSave` runs
  /// before that and `onAnswered` after it.
  func sirenAthenaPermission(
    for athena: Binding<Athena?>,
    willSave: @escaping (Athena, Bool) -> Void = { _, _ in },
    onAnswered: @escaping () -> Void = {}
  ) -> some View {
    sheet(item: athena) { item in
      if let profile = Audiobookshelf.shared.authentication.server {
        SirenAthenaPermissionView(athena: item, profileID: profile.id, username: profile.username) {
          isAllowed,
          provider in
          willSave(item, isAllowed)
          // Saying no to an Athena that was never saved leaves nothing to remember.
          if Athena.saved?.url == item.url {
            Task {
              await SirenAthenaPicks.shared.share(isAllowed, with: item, provider: provider, profileID: profile.id)
              onAnswered()
            }
          }
        }
      }
    }
  }
}

/// What Siren would share with Athena, and where it goes, with Allow and Don't Allow. Nothing is
/// sent before Allow except a check of which AI service Athena uses. Swiping it away leaves the
/// question open.
struct SirenAthenaPermissionView: View {
  let athena: Athena
  let profileID: String
  var username: String?
  var onAnswer: (_ isAllowed: Bool, _ provider: String?) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var health: Athena.Health?
  @State private var failed = false

  private var host: String { athena.url.host() ?? athena.url.absoluteString }

  var body: some View {
    NavigationStack {
      Form {
        // First, so the AI service is on screen before anyone can allow it.
        Section {
          aiService
          Label(
            "Athena at \(host), run by you or someone you know. Inceptyon Labs gets none of it.",
            systemImage: "house"
          )
        } header: {
          Text("To pick your next books, Siren would share with")
        }
        Section {
          Label(
            "Up to 2,000 books in your library: title, author, narrator, series, genres, length, year and rating",
            systemImage: "books.vertical"
          )
          Label("The books you've liked, finished, started and not started", systemImage: "headphones")
          Label("Your Audiobookshelf sign-in, so Athena can check it's you", systemImage: "key")
        } header: {
          if let username {
            Text("What it would share for \(username)")
          } else {
            Text("What it would share")
          }
        }
        Section {
          Label("Up to once a day when you open Home, and when you tap New Picks", systemImage: "clock")
          Link(destination: URL(string: "https://inceptyon.io/siren/privacy")!) {
            Label("Privacy Policy", systemImage: "hand.raised")
          }
        } header: {
          Text("When")
        } footer: {
          Text(
            "Change this any time in Book Requests. Siren asks again if the address or the AI service changes. Kids profiles never share."
          )
        }
      }
      .foregroundStyle(SirenTheme.ink)
      .scrollContentBackground(.hidden)
      .background(SirenTheme.ground)
      .navigationTitle("Share with Athena?")
      .navigationBarTitleDisplayMode(.inline)
      .safeAreaInset(edge: .bottom) { buttons }
    }
    .tint(SirenTheme.tint)
    .task { await check() }
  }

  @ViewBuilder private var aiService: some View {
    if let health {
      if let name = health.providerName {
        Label(
          "\(name), the AI service Athena uses. It gets your library and listening, but not your sign-in.",
          systemImage: "sparkles"
        )
      } else if health.provider == "local" {
        Label(
          "A local AI model, set up by whoever runs Athena. It gets your library and listening, but not your sign-in.",
          systemImage: "sparkles"
        )
      } else {
        Label(
          "The AI service chosen by whoever runs Athena. This Athena doesn't say which one, so ask them before you allow it.",
          systemImage: "sparkles"
        )
      }
    } else if failed {
      Label(
        "Siren couldn't ask Athena which AI service it uses. You can allow sharing once it can.",
        systemImage: "exclamationmark.triangle"
      )
    } else {
      HStack(spacing: 12) {
        ProgressView()
        Text("Checking which AI service Athena uses…")
      }
    }
  }

  private var buttons: some View {
    VStack(spacing: 10) {
      Button {
        if failed { Task { await check() } } else { answer(true) }
      } label: {
        Text(failed ? "Try Again" : "Allow").frame(maxWidth: .infinity)
      }
      .buttonStyle(.borderedProminent)
      .foregroundStyle(SirenTheme.onTint)
      .disabled(health == nil && !failed)
      Button {
        answer(false)
      } label: {
        Text("Don't Allow").frame(maxWidth: .infinity)
      }
      .buttonStyle(.bordered)
    }
    .font(.headline)
    .controlSize(.large)
    .padding(.horizontal, 20)
    .padding(.vertical, 12)
    .frame(maxWidth: 560)
    .frame(maxWidth: .infinity)
    .background(.bar)
  }

  private func check() async {
    failed = false
    do {
      health = try await athena.health()
    } catch {
      failed = !(error is CancellationError)
    }
  }

  private func answer(_ isAllowed: Bool) {
    // The profile can change while this is up; its answer mustn't go to another one.
    if Audiobookshelf.shared.authentication.server?.id == profileID {
      onAnswer(isAllowed, health?.provider)
    }
    dismiss()
  }
}
