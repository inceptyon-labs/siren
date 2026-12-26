import API
import RichText
import SwiftUI

extension PodcastDetailsView {
  var title: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .firstTextBaseline) {
        Text(model.title)
          .font(.title)
          .fontWeight(.bold)

        if model.isExplicit {
          Image(systemName: "e.square.fill")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if let author = model.author {
        Text(author)
          .font(.title3)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  var metadataSection: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Metadata")
        .font(.headline)

      VStack(alignment: .leading, spacing: 8) {
        if let language = model.language {
          HStack {
            Image(systemName: "globe")
              .accessibilityHidden(true)
            Text("**Language:** \(language)")
          }
          .font(.subheadline)
        }

        if !model.episodesLoading {
          HStack {
            Image(systemName: "mic")
              .accessibilityHidden(true)
            Text("**Episodes:** \(model.episodeCount)")
          }
          .font(.subheadline)
        }

        if let podcastType = model.podcastType {
          HStack {
            Image(systemName: "antenna.radiowaves.left.and.right")
              .accessibilityHidden(true)
            Text("**Type:** \(podcastType.capitalized)")
          }
          .font(.subheadline)
        }

        if let durationText = model.durationText {
          HStack {
            Image(systemName: "clock")
              .accessibilityHidden(true)
            Text("**Duration:** \(durationText)")
          }
          .font(.subheadline)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  func genresSection(_ genres: [String]) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Genres")
        .font(.headline)

      FlowLayout(spacing: 4) {
        ForEach(genres, id: \.self) { genre in
          NavigationLink(value: NavigationDestination.genre(name: genre, libraryID: model.libraryID)) {
            Chip(
              title: genre,
              icon: "theatermasks.fill",
              color: .gray
            )
          }
          .disabled(model.libraryID == nil)
        }
      }
    }
  }

  func tagsSection(_ tags: [String]) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Tags")
        .font(.headline)

      FlowLayout(spacing: 4) {
        ForEach(tags, id: \.self) { tag in
          NavigationLink(value: NavigationDestination.tag(name: tag, libraryID: model.libraryID)) {
            Chip(
              title: tag,
              icon: "tag.fill",
              color: .gray
            )
          }
          .disabled(model.libraryID == nil)
        }
      }
    }
  }

  func descriptionSection(_ description: String) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Description")
        .font(.headline)
        .accessibilityAddTraits(.isButton)  // SIREN
        .accessibilityHint(isDescriptionExpanded ? "Shows less" : "Shows all of it")  // SIREN
        .accessibilityAction { isDescriptionExpanded.toggle() }  // SIREN

      ZStack(alignment: .bottom) {
        RichText(
          html: description,
          configuration: Configuration(
            customCSS: "body { font: -apple-system-subheadline; }"
          )
        )
        .frame(maxHeight: isDescriptionExpanded ? nil : 180, alignment: .top)
        .contentShape(.rect)
        .clipped()
        .allowsHitTesting(false)

        if !isDescriptionExpanded {
          LinearGradient(
            colors: [.clear, theme.colors.background.page],
            startPoint: .top,
            endPoint: .bottom
          )
          .frame(height: 60)
          .accessibilityHidden(true)
        }
      }
    }
    .contentShape(.rect)
    .onTapGesture {
      withAnimation(.easeInOut(duration: 0.25)) {
        isDescriptionExpanded.toggle()
      }
    }
    .textSelection(.enabled)
  }
}
