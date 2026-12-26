import SwiftUI

extension BookDetailsView {
  var actionButtons: some View {
    VStack(spacing: 12) {
      if model.metadata.hasAudio {
        playButton
      }

      if isNarrationButtonVisible {
        Button(action: model.onDownloadTapped) {
          narrationButtonLabel
            .frame(maxWidth: .infinity)
            .padding()
            .background {
              actionBackground(progress: coverDownloadProgress)
                .animation(.linear(duration: 0.5), value: coverDownloadProgress)
            }
            .foregroundColor(.white)
            .cornerRadius(12)
        }
        .disabled(model.isPreparingNarration)
      }

      if model.metadata.isEbook {
        Button(action: model.onReadTapped) {
          Label("Read", systemImage: "book.fill")
            .frame(maxWidth: .infinity)
            .padding()
            .background {
              actionBackground(progress: model.progress.ebook)
            }
            .foregroundColor(.white)
            .cornerRadius(12)
        }
      }
    }
  }

  private var playButton: some View {
    Button(action: model.onPlayTapped) {
      Label(
        playButtonText,
        systemImage: model.isPlaying ? "pause.fill" : "play.fill"
      )
      .frame(maxWidth: .infinity)
      .padding()
      .background {
        actionBackground(progress: model.progress.audio)
      }
      .foregroundColor(.white)
      .cornerRadius(12)
    }
  }

  private var playButtonText: LocalizedStringResource {
    if model.isPlaying {
      "Pause"
    } else if model.progressCard?.isFinished == true {
      "Listen Again"
    } else if model.progress.audio > 0 {
      "Continue Listening"
    } else {
      "Play"
    }
  }

  private var isNarrationButtonVisible: Bool {
    model.metadata.narrationSize != nil && !model.metadata.hasAudio
      && (model.downloadState != .downloaded || model.isPreparingNarration)
  }

  @ViewBuilder
  private var narrationButtonLabel: some View {
    if model.isPreparingNarration {
      Label {
        Text("Preparing Narration…")
      } icon: {
        ProgressView()
          .tint(.white)
      }
    } else if case .downloading = model.downloadState {
      Label("Downloading…", systemImage: "arrow.down.circle")
    } else {
      Label("Download to Listen", systemImage: "arrow.down.circle")
    }
  }

  @ViewBuilder
  func actionBackground(progress: Double?) -> some View {
    if let progress, progress >= 0.01 {
      GeometryReader { geometry in
        ZStack(alignment: .leading) {
          Color.accentColor.opacity(0.6)

          Rectangle()
            .fill(Color.accentColor)
            .frame(width: geometry.size.width * progress)
        }
      }
    } else {
      Color.accentColor
    }
  }
}
