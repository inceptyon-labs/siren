import Combine
import SwiftUI

/// What the playlist pinned to Home downloads and removes by itself.
struct PinnedPlaylistPreferencesSheet: View {
  @ObservedObject var model: CollectionDetailPage.Model

  var body: some View {
    VStack(spacing: 0) {
      Text("Pinned Playlist")
        .font(.title3)
        .fontWeight(.semibold)
        .padding(.top, 32)
        .padding(.bottom, 20)

      VStack(spacing: 0) {
        HStack {
          Text("Auto-Download")
            .font(.subheadline)
            .bold()

          Spacer()

          Picker(
            "Auto-Download",
            selection: Binding(
              get: { model.autoDownload },
              set: { model.onAutoDownloadChanged($0) }
            )
          ) {
            ForEach(AutoDownloadMode.allCases, id: \.rawValue) { mode in
              Text(mode.displayName).tag(mode)
                .foregroundStyle(.secondary)
            }
          }
          .labelsHidden()
        }
        .padding(.horizontal)
        .padding(.vertical, 12)

        Divider()
          .padding(.leading)

        Toggle(
          "Remove Completed",
          isOn: Binding(
            get: { model.removeCompleted },
            set: { model.onRemoveCompletedChanged($0) }
          )
        )
        .font(.subheadline)
        .bold()
        .padding(.horizontal)
        .padding(.vertical, 12)
      }
      .background(.regularMaterial, in: .rect(cornerRadius: 12))
      .padding(.horizontal)
      .padding(.bottom, 32)
    }
  }
}
