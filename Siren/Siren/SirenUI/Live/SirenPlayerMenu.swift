import API
import SwiftUI

/// The player's ⋯ menu. A view of its own, given only what it shows: the player updates every second,
/// and many times a second during a download, and a menu rebuilt under a tap ignores it. Use it with
/// `.equatable()`: SwiftUI can't tell that the closure and the binding are the same as before.
struct SirenPlayerMenu: View, Equatable {
  let model: BookPlayer.Model
  /// The book's download, without its progress.
  let download: DownloadManager.DownloadState
  @Binding var showingSend: Bool
  let onGoToBook: (String) -> Void

  @AppStorage(SirenSettings.voiceBoost) private var voiceBoost = false
  @AppStorage(SirenSettings.trimSilence) private var trimSilence = false
  @AppStorage(SirenSettings.trimSilenceStrong) private var trimStrong = false
  @AppStorage(SirenSettings.trimSilenceSaved) private var trimSaved = 0.0
  @AppStorage(SirenSettings.recaps) private var recapsOn = true
  @ObservedObject private var authentication = Audiobookshelf.shared.authentication

  static func == (a: Self, b: Self) -> Bool {
    a.model === b.model && a.download == b.download
  }

  private enum TrimLevel { case off, normal, strong }

  private var trimLevel: TrimLevel {
    trimSilence ? (trimStrong ? .strong : .normal) : .off
  }

  private func setTrimLevel(_ level: TrimLevel) {
    trimSilence = level != .off
    if level != .off { trimStrong = level == .strong }
  }

  /// The line above the Trim Silence levels. It only works on downloaded books, so a streamed one
  /// says so. While voice boost or the equalizer is on, it says it trims less: their audio tap takes
  /// almost a second to restart after each jump, so pauses stay about 1.1 s long. Once it has saved a
  /// minute, it says how much.
  private var trimNote: String? {
    switch download {
    case .notDownloaded:
      return model.podcastID == nil
        ? String(localized: "Only works on downloaded books") : String(localized: "Only works on downloaded episodes")
    case .downloading: return String(localized: "Starts when the download finishes")
    case .downloaded: break
    }
    if trimSilence, voiceBoost { return String(localized: "Trims less with Voice Boost on") }
    if trimSilence, model.equalizer.isEnabled { return String(localized: "Trims less with Equalizer on") }
    guard trimSaved >= 60 else { return nil }
    let saved = Duration.seconds(trimSaved).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    return String(localized: "Saved \(saved)")
  }

  private var trimMenu: some View {
    Menu("Trim Silence", systemImage: "waveform.badge.minus") {
      Section {
        // Not a Picker: a menu leaves out the header above one
        trimToggle("Off", .off)
        trimToggle("Normal", .normal)
        trimToggle("Strong", .strong)
      } header: {
        if let trimNote { Text(trimNote) }
      }
      if download == .notDownloaded, authentication.server?.permissions?.download == true {
        Section {
          Button("Download", systemImage: "arrow.down.circle", action: model.onDownloadTapped)
        }
      }
    }
  }

  private func trimToggle(_ title: LocalizedStringKey, _ level: TrimLevel) -> some View {
    Toggle(title, isOn: Binding(get: { trimLevel == level }, set: { _ in setTrimLevel(level) }))
  }

  var body: some View {
    if model.podcastID == nil {
      Button("Go to Book", systemImage: "book") { onGoToBook(model.id) }
    }
    if model.podcastID == nil, authentication.isSirenAdmin {
      Button("Send…", systemImage: "paperplane") { showingSend = true }
    }
    if !ProcessInfo.processInfo.isMacCatalystApp {
      Button("Car Mode", systemImage: "car") { SirenCarMode.shared.open() }
    }
    Button("Queue", systemImage: "list.number") { model.isQueuePresented = true }
    if model.history != nil {
      Button("History", systemImage: "clock.arrow.circlepath", action: model.onHistoryTapped)
    }
    Button("Volume", systemImage: "speaker.wave.2") { model.volume.isPresented = true }
    Button("Equalizer", systemImage: "slider.vertical.3") { model.equalizer.isPresented = true }
    Toggle("Voice Boost", systemImage: "person.wave.2", isOn: $voiceBoost)
    trimMenu
    if SirenRecaps.isSupported {
      Toggle(isOn: $recapsOn) {
        Label {
          Text("Recaps")
          Text("When you come back to a book")
        } icon: {
          Image(systemName: "text.quote")
        }
      }
    }
    Button("Player Settings", systemImage: "gearshape") { model.isSettingsPresented = true }
  }
}
