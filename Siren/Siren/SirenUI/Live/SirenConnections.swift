import API
import SirenKit
import SwiftUI

/// Every server Siren uses, in one list: the Audiobookshelf sign-ins, then ReadMeABook and Athena,
/// which are optional.
struct SirenConnectionsView: View {
  @ObservedObject private var authentication = Audiobookshelf.shared.authentication
  /// Publishes when a sign-in is logged out; `authentication` doesn't.
  @ObservedObject private var libraries = Audiobookshelf.shared.libraries
  @State private var requests = SirenRequests.shared
  @State private var picks = SirenAthenaPicks.shared
  @State private var pro = SirenPro.shared
  @State private var readMeABook = Status.checking
  @State private var athena = Status.checking
  @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 26

  var body: some View {
    List {
      Section {
        ForEach(servers, id: \.id) { server in
          Button {
            Task {
              // Another profile's sign-in needs its Face ID when it asks for one.
              guard await SirenProfiles.shared.mayOpen(server.id) else { return }
              SirenRouter.shared.push(SirenRoute.server(server.id))
            }
          } label: {
            HStack {
              row(
                name(of: server),
                systemImage: "books.vertical",
                detail: detail(of: server),
                status: status(of: server)
              )
              Spacer(minLength: 8)
              Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
        Button("Add Server or Sign-In", systemImage: "plus") {
          SirenRouter.shared.push(SirenRoute.server(nil))
        }
      } header: {
        Text("Audiobookshelf")
      } footer: {
        Text("Your library, playback and progress.")
      }
      .listRowBackground(SirenTheme.raised)

      Section {
        NavigationLink(value: SirenRoute.requests) {
          row(
            "ReadMeABook",
            systemImage: "tray.and.arrow.down",
            detail: String(localized: "Request books you don't have"),
            status: pro.isUnlocked ? readMeABook : .off(String(localized: "Needs Siren Pro"))
          )
        }
        NavigationLink(value: SirenRoute.athena) {
          row(
            "Athena",
            systemImage: "sparkles",
            detail: String(localized: "AI picks for your next book"),
            status: pro.isUnlocked ? athena : .off(String(localized: "Needs Siren Pro"))
          )
        }
      } header: {
        Text("Optional Servers")
      } footer: {
        Text("Siren works without these. Like Audiobookshelf, you or someone in your household runs them.")
      }
      .listRowBackground(SirenTheme.raised)
    }
    .listStyle(.insetGrouped)
    .scrollContentBackground(.hidden)
    .background(SirenTheme.ground)
    .tint(SirenTheme.tint)
    .navigationTitle("Connections")
    .navigationBarTitleDisplayMode(.inline)
    // Again after coming back from one of the pages, which may have changed it.
    .task(id: pro.isUnlocked) {
      guard pro.isUnlocked else { return }
      async let requestsChecked: Void = checkReadMeABook()
      async let athenaChecked: Void = checkAthena()
      _ = await (requestsChecked, athenaChecked)
    }
    .sirenGrownUpsOnly()
  }

  // MARK: Rows

  private enum Status {
    case checking
    case on(String)
    case off(String)
    case problem(String)
  }

  private func row(_ name: String, systemImage: String, detail: String, status: Status?) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 14) {
      Image(systemName: systemImage)
        .font(.body.weight(.semibold))
        .foregroundStyle(SirenTheme.tint)
        .frame(width: iconWidth)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text(name)
          .font(.body)
          .foregroundStyle(SirenTheme.ink)
        if !detail.isEmpty {
          Text(detail)
            .font(.subheadline)
            .foregroundStyle(SirenTheme.secondary)
        }
        if let status {
          statusLine(status)
            .font(.footnote)
            .foregroundStyle(SirenTheme.secondary)
        }
      }
      .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }
    .padding(.vertical, 2)
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private func statusLine(_ status: Status) -> some View {
    switch status {
    case .checking: Text("Checking…")
    case .on(let text): statusLine(text, systemImage: "checkmark.circle.fill", color: .green)
    case .off(let text): Text(text)
    case .problem(let text): statusLine(text, systemImage: "exclamationmark.triangle.fill", color: .orange)
    }
  }

  private func statusLine(_ text: String, systemImage: String, color: Color) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 5) {
      Image(systemName: systemImage).foregroundStyle(color).accessibilityHidden(true)
      Text(text)
    }
  }

  // MARK: Audiobookshelf

  private var servers: [Server] {
    authentication.servers.values.sorted {
      (name(of: $0), $0.username ?? "") < (name(of: $1), $1.username ?? "")
    }
  }

  private func name(of server: Server) -> String {
    server.alias ?? server.baseURL.host() ?? server.baseURL.absoluteString
  }

  private func detail(of server: Server) -> String {
    [server.username, server.alias == nil ? nil : server.baseURL.host()].compactMap(\.self).joined(separator: " · ")
  }

  /// Nil for a sign-in Siren hasn't used since it opened.
  private func status(of server: Server) -> Status? {
    switch server.status {
    case .connected: .on(String(localized: "Connected"))
    case .connectionError: .problem(String(localized: "Can't reach it"))
    case .authenticationError: .problem(String(localized: "Signed out"))
    case nil: nil
    }
  }

  // MARK: Optional servers

  private func checkReadMeABook() async {
    requests.sync()
    guard let client = requests.client else {
      readMeABook = .off(String(localized: "Not connected"))
      return
    }
    do {
      let user = try await client.me()
      readMeABook = .on(
        user.username.map { String(localized: "Connected as \($0)") } ?? String(localized: "Connected")
      )
    } catch let failure as ReadMeABook.Failure {
      readMeABook = .problem(failure.localizedDescription)
    } catch {
      if !Task.isCancelled { readMeABook = .problem(String(localized: "Can't reach it")) }
    }
  }

  private func checkAthena() async {
    guard let saved = Athena.saved else {
      athena = .off(String(localized: "Not connected"))
      return
    }
    do {
      let health = try await saved.health()
      let isSharing = authentication.server.flatMap { saved.sharing(for: $0.id) }?.isAllowed ?? false
      if health.books != true {
        athena = .problem(String(localized: "Its Audiobookshelf or AI model isn't set up"))
      } else if isSharing, !picks.needsPermission {
        athena = .on(String(localized: "Connected"))
      } else {
        athena = .off(String(localized: "Connected, but sharing is off"))
      }
    } catch {
      if !Task.isCancelled { athena = .problem(String(localized: "Can't reach it")) }
    }
  }
}
