import SwiftUI

// One episode in a podcast's list, with its play button.
struct PodcastEpisodeRow: View {
  let episode: PodcastDetailsView.Model.Episode
  let isCurrentlyPlaying: Bool
  let onPlay: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
          if let season = episode.season, !season.isEmpty, let ep = episode.episode, !ep.isEmpty {
            Text("S\(season)E\(ep)")
              .font(.caption2)
              .fontWeight(.medium)
              .foregroundStyle(.secondary)
          } else if let ep = episode.episode, !ep.isEmpty {
            Text("E\(ep)")
              .font(.caption2)
              .fontWeight(.medium)
              .foregroundStyle(.secondary)
          }

          Text(episode.title)
            .font(.subheadline)
            .fontWeight(.medium)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
        }

        if let publishedAt = episode.publishedAt {
          Text(publishedAt.formatted(date: .abbreviated, time: .omitted))
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        if let summary = episode.summary, !summary.isEmpty {
          Text(summary)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
        }

        HStack(spacing: 8) {
          playButton

          switch episode.downloadState {
          case .notDownloaded:
            EmptyView()
          case .downloading(let progress):
            ProgressView(value: progress)
              .progressViewStyle(GaugeProgressViewStyle(lineWidth: 3))
              .frame(width: 18, height: 18)
              .accessibilityLabel("Downloading…")
          case .downloaded:
            Image(systemName: "arrow.down.circle.fill")
              .font(.title3)
              .foregroundStyle(.green)
              .accessibilityLabel("Downloaded")
          }
        }

        if episode.progress > 0 {
          ProgressView(value: min(episode.progress, 1.0))
            .tint(.accentColor)
        }
      }

      Spacer(minLength: 0)

      Image(systemName: "chevron.right")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .padding(.vertical, 10)
    .contentShape(.rect)
  }

  private var playButton: some View {
    return Button {
      onPlay()
    } label: {
      Label {
        Text(playButtonText)
      } icon: {
        Image(systemName: isCurrentlyPlaying ? "pause.fill" : "play.fill")
      }
      .font(.caption)
      .fontWeight(.medium)
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .foregroundStyle(isCurrentlyPlaying ? .white : Color.accentColor)
      .background(isCurrentlyPlaying ? Color.accentColor : Color.accentColor.opacity(0.15))
      .clipShape(.capsule)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(isCurrentlyPlaying ? "Pause" : "Play")
    .accessibilityValue(
      playButtonAccessibilityValue
    )
  }

  private var playButtonText: String {
    if isCurrentlyPlaying {
      return "Pause"
    }
    if episode.isCompleted {
      return "Played"
    }
    guard let duration = episode.duration, duration > 0 else {
      return "Play"
    }
    let seconds: Double
    if episode.progress > 0 {
      seconds = duration * (1 - episode.progress)
    } else {
      seconds = duration
    }
    let text = Duration.seconds(seconds).formatted(
      .units(allowed: [.hours, .minutes], width: .narrow)
    )
    if episode.progress > 0 {
      return "\(text) left"
    }
    return text
  }

  private var playButtonAccessibilityValue: String {
    if isCurrentlyPlaying {
      return ""
    }
    if episode.isCompleted {
      return String(localized: "Played")
    }
    guard let duration = episode.duration, duration > 0 else {
      return ""
    }
    if episode.progress > 0 {
      return (duration * (1 - episode.progress)).accessibilityTimeRemaining
    }
    return Duration.seconds(duration).formatted(
      .units(allowed: [.hours, .minutes], width: .wide)
    )
  }
}
