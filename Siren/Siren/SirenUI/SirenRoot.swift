import API
import SirenKit
import SwiftUI

enum PlayerArt: Int, CaseIterable, Identifiable {
  case cover, map, voice
  var id: Int { rawValue }
  var label: LocalizedStringKey {
    switch self {
    case .cover: "Cover"
    case .map: "Map"
    case .voice: "Voice print"
    }
  }

  var detail: LocalizedStringKey {
    switch self {
    case .cover: "The cover, large"
    case .map: "Fog lifts along your route"
    case .voice: "A ridge for every chapter"
    }
  }
}

enum SirenTab: Hashable { case home, library, household, search }

enum SirenRoute: Hashable {
  case book(String)
  case progressArt
  case profiles
  case connections
  /// An Audiobookshelf sign-in by server ID; nil adds one.
  case server(String?)
  case requests
  case athena
  case popular
  /// Search for a popular book Audible lists under another title.
  case findPopular(PopularBooks.Entry)
  case smartPlaylist(UUID)
}

/// Upstream's screens for podcast libraries, Siren's otherwise. Debug builds open a demo screen
/// instead with `-SirenDemo <screen>`.
struct SirenRootSwitch: View {
  @ObservedObject private var libraries = Audiobookshelf.shared.libraries

  var body: some View {
    root.task { SirenMac.configure() }
  }

  @ViewBuilder private var root: some View {
    #if DEBUG
    if let screen = SirenDemoScreen.requested {
      SirenDemoScreenView(screen: screen)
    } else {
      // SIREN: -SirenScreenshotServer signs in before the app's startup checks
      app(content.modifier(SirenScreenshotGate()))
    }
    #else
    app(content)
    #endif
  }

  @ViewBuilder private var content: some View {
    if libraries.current?.mediaType == .podcast {
      ContentView()
    } else {
      SirenLiveRoot()
    }
  }

  // Above both roots, so a podcast library can't skip a profile's Face ID check.
  private func app(_ content: some View) -> some View {
    content.overlay { SirenProfileGate() }
  }
}

extension View {
  /// Full-page player sheet on iPad; iPhone sheets are already full height.
  @ViewBuilder func sirenPageSizing() -> some View {
    if #available(iOS 18.0, *) {
      presentationSizing(.page)
    } else {
      self
    }
  }
}
