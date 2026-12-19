import SwiftUI

/// A bare Slider in different containers, showing the order of its callbacks: T/F for
/// onEditingChanged(true/false), w for a run of binding writes.
@main struct HostApp: App {
  var body: some Scene { WindowGroup { Root() } }
}

struct Root: View {
  private let mode = UserDefaults.standard.string(forKey: "Mode") ?? "plain"

  var body: some View {
    switch mode {
    case "scroll": ScrollView { Probe() }
    case "scrollDisabled": ScrollView { Probe() }.scrollDisabled(true)
    case "sheet": Color.gray.sheet(isPresented: .constant(true)) { Probe() }
    case "sheetIndicator":
      Color.gray.sheet(isPresented: .constant(true)) { Probe().presentationDragIndicator(.visible) }
    case "sheetScrollDisabled":
      Color.gray.sheet(isPresented: .constant(true)) {
        GeometryReader { geo in
          ScrollView { Probe().frame(minHeight: geo.size.height) }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDisabled(true)
        }
        .presentationDragIndicator(.visible)
      }
    case "cover": Color.gray.fullScreenCover(isPresented: .constant(true)) { Probe() }
    case "snapshot": SnapshotParent(live: false)
    case "staleState": StaleState()
    case "minimalFix": SnapshotParent(live: false, minimalFix: true)
    case "observableLive": SnapshotParent(live: true)
    default: Probe()
    }
  }
}

struct Probe: View {
  @State private var value = 0.5
  @State private var log: [String] = []

  var body: some View {
    VStack(spacing: 24) {
      Spacer()
      Slider(
        value: Binding(
          get: { value },
          set: {
            value = $0; note("w")
          }
        ),
        onEditingChanged: { note($0 ? "T" : "F") }
      )
      Text(log.isEmpty ? "-" : log.joined()).accessibilityIdentifier("log")
      Spacer()
    }
    .padding(24)
  }

  private func note(_ event: String) {
    if event == "w", log.last == "w" { return }
    log.append(event)
  }
}

/// Siren's old wiring: the parent reads an @Observable model into a struct of values and closures,
/// and the child's binding reads the struct, so its getter is one render behind its setter.
@Observable final class ProbeModel {
  var progress = 0.5
  var log: [String] = []

  func note(_ event: String) {
    if event == "w", log.last == "w" { return }
    log.append(event)
  }
}

struct Snapshot {
  var position: Double
  var onScrub: (Double, Bool) -> Void
}

/// No model: local state, but the getter returns the value captured when the body ran.
struct StaleState: View {
  @State private var value = 0.5
  @State private var log: [String] = []

  var body: some View {
    let captured = value
    VStack(spacing: 24) {
      Spacer()
      Slider(
        value: Binding(
          get: { captured },
          set: {
            value = $0; note("w")
          }
        ),
        onEditingChanged: { note($0 ? "T" : "F") }
      )
      Text(log.isEmpty ? "-" : log.joined()).accessibilityIdentifier("log")
      Spacer()
    }
    .padding(24)
  }

  private func note(_ event: String) {
    if event == "w", log.last == "w" { return }
    log.append(event)
  }
}

struct SnapshotParent: View {
  let live: Bool
  var minimalFix = false
  @State private var model = ProbeModel()

  var body: some View {
    let model = model
    SnapshotChild(
      snapshot: Snapshot(position: model.progress) { value, isDragging in
        model.progress = value
        model.note(isDragging ? "w" : "F")
      },
      model: model,
      live: live,
      minimalFix: minimalFix
    )
  }
}

struct SnapshotChild: View {
  let snapshot: Snapshot
  let model: ProbeModel
  let live: Bool
  var minimalFix = false
  @State private var scrubValue: Double?

  var body: some View {
    VStack(spacing: 24) {
      Spacer()
      if minimalFix {
        // The smallest change: the drag's value lives in this view, and the release seeks to it.
        Slider(
          value: Binding(
            get: { scrubValue ?? snapshot.position },
            set: {
              scrubValue = $0; model.note("w")
            }
          ),
          onEditingChanged: { editing in
            if editing { model.note("T") }
            guard !editing, let value = scrubValue else { return }
            scrubValue = nil
            snapshot.onScrub(value, false)
          }
        )
      } else {
        Slider(
          value: Binding(get: { live ? model.progress : snapshot.position }, set: { snapshot.onScrub($0, true) }),
          onEditingChanged: { editing in
            if editing { model.note("T") } else { snapshot.onScrub(snapshot.position, false) }
          }
        )
      }
      Text(model.log.isEmpty ? "-" : model.log.joined()).accessibilityIdentifier("log")
      Text("\(snapshot.position)")
      Spacer()
    }
    .padding(24)
  }
}
