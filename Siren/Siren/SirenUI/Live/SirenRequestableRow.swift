import SwiftUI

/// A book you may not have yet: its place on a list, cover, title and author, then one line with its
/// rating at the left and where it stands with you at the right.
struct SirenRequestableRow<Details: View, Control: View>: View {
  var rank: Int?
  let book: SirenBook
  let byline: String
  @ViewBuilder var details: Details
  @ViewBuilder var control: Control

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @ScaledMetric(relativeTo: .headline) private var rankWidth: CGFloat = 24

  private static var coverSide: CGFloat { 84 }

  var body: some View {
    // The largest text sizes need the whole width.
    let layout =
      dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
      : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
    layout {
      HStack(alignment: .top, spacing: 8) {
        if let rank {
          Text(rank, format: .number)
            .font(.headline)
            .foregroundStyle(SirenTheme.secondary)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: rankWidth, alignment: .leading)
        }
        RevealCover(book: book, cornerRadius: 5, shadow: false)
          .frame(width: Self.coverSide, height: Self.coverSide)
          .accessibilityHidden(true)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(book.title)
          .font(SirenType.bookTitle(.body))
          .foregroundStyle(SirenTheme.ink)
          .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
        Text(byline)
          .font(.subheadline)
          .foregroundStyle(SirenTheme.secondary)
          .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        Spacer(minLength: 6)
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) {
            details
            Spacer(minLength: 0)
            control.fixedSize()
          }
          // As tall with a status as with a button, so a row doesn't shrink once it's requested.
          .frame(minHeight: 30)
          VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) { details }
            control
          }
        }
      }
      .frame(maxWidth: .infinity, minHeight: Self.coverSide, alignment: .leading)
      .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }
    .padding(.vertical, 4)
  }
}

/// Asks ReadMeABook for a book.
struct SirenRequestButton: View {
  let title: String
  let isRequesting: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      if isRequesting {
        ProgressView()
      } else {
        Text("Request")
      }
    }
    .buttonStyle(SirenRowCapsuleStyle())
    .disabled(isRequesting)
    .accessibilityLabel("Request \(title)")
  }
}

/// "✓ Read", where Request would be, for a book you marked as already read.
struct SirenReadStatus: View {
  var body: some View { SirenRequestStatus(String(localized: "Read")) }
}

/// Opens a listed book you already have.
struct SirenInLibraryButton: View {
  let title: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Image(systemName: "checkmark").accessibilityHidden(true)
        Text("In Library")
      }
      .font(.footnote.weight(.semibold))
      .foregroundStyle(SirenTheme.tint)
      .frame(minHeight: 30)
      .contentShape(Rectangle().inset(by: -7))
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Open \(title) in your library")
  }
}

/// A button at the end of a row. It takes 30pt of the row and 44pt of touches.
struct SirenRowCapsuleStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(SirenTheme.tint)
      .padding(.horizontal, 14)
      .frame(minWidth: 76, minHeight: 30)
      .background(SirenTheme.tintWash, in: Capsule())
      .contentShape(Rectangle().inset(by: -7))
      .opacity(configuration.isPressed ? 0.7 : 1)
  }
}
