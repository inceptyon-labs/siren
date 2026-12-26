import RichText
import SwiftUI

extension BookDetailsView {
  var title: some View {
    var result = Text(model.title)
      .font(.title)
      .fontWeight(.bold)

    if model.flags.contains(.explicit) {
      result =
        result
        + Text(verbatim: " ")
        + Text(Image(systemName: "e.square.fill"))
        .font(.footnote)
        .baselineOffset(8)
        .foregroundStyle(.secondary)
    }

    if model.flags.contains(.abridged) {
      result =
        result
        + Text(verbatim: " ")
        + Text(Image(systemName: "a.square.fill"))
        .font(.footnote)
        .baselineOffset(8)
        .foregroundStyle(.secondary)
    }

    return VStack(alignment: .leading, spacing: 4) {
      result
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)

      if let subtitle = model.subtitle {
        Text(subtitle)
          .font(.title3)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  var headerSection: some View {
    VStack(alignment: .leading, spacing: 16) {
      if !model.authors.isEmpty {
        VStack(alignment: .leading, spacing: 12) {
          Text("Authors")
            .font(.headline)

          FlowLayout(spacing: 4) {
            ForEach(model.authors, id: \.id) { author in
              NavigationLink(
                value: NavigationDestination.author(id: author.id, name: author.name, libraryID: model.libraryID)
              ) {
                Chip(
                  title: author.name,
                  icon: "person.circle.fill",
                  color: .blue
                )
                .accessibilityLabel("\(author.name) author")
              }
              .disabled(model.libraryID == nil)
            }
          }
        }
      }

      if model.metadata.hasAudio && !model.narrators.isEmpty {
        VStack(alignment: .leading, spacing: 12) {
          Text("Narrators")
            .font(.headline)

          FlowLayout(spacing: 4) {
            ForEach(model.narrators, id: \.self) { narrator in
              NavigationLink(value: NavigationDestination.narrator(name: narrator, libraryID: model.libraryID)) {
                Chip(
                  title: narrator,
                  icon: "person.wave.2.fill",
                  color: .blue
                )
                .accessibilityLabel("\(narrator) narrator")
              }
              .disabled(model.libraryID == nil)
            }
          }
        }
      }

      if !model.series.isEmpty {
        VStack(alignment: .leading, spacing: 12) {
          Text("Series")
            .font(.headline)

          FlowLayout(spacing: 4) {
            ForEach(model.series, id: \.id) { series in
              NavigationLink(
                value: NavigationDestination.series(id: series.id, name: series.name, libraryID: model.libraryID)
              ) {
                Chip(
                  title: series.sequence.isEmpty
                    ? series.name : "\(series.name) #\(series.sequence)",
                  icon: "square.stack.3d.up.fill",
                  color: .orange
                )
              }
              .disabled(model.libraryID == nil)
            }
          }
        }
      }
    }
    .textSelection(.enabled)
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
