import SwiftUI

/// Takes the place of a list whose first load failed, so it isn't mistaken for an empty one.
struct SirenLoadError: View {
  let title: LocalizedStringResource
  let message: String
  let onRetry: () -> Void

  var body: some View {
    ContentUnavailableView {
      Label(title, systemImage: "exclamationmark.triangle")
    } description: {
      Text(message)
    } actions: {
      Button("Try Again", action: onRetry)
    }
  }
}
