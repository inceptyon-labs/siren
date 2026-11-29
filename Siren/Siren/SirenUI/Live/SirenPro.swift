import StoreKit
import SwiftUI

/// Siren Pro: one purchase, shared through Family Sharing, for the household features: sending
/// books, profiles, server admin and invites, book requests and recommendations. Playing,
/// downloads, sync, CarPlay and the Watch stay free.
@MainActor @Observable
final class SirenPro {
  static let shared = SirenPro()
  static let productID = "com.inceptyon.siren.pro"

  /// The last answer from StoreKit, so Home doesn't show locked for a moment at launch.
  private(set) var isUnlocked = UserDefaults.standard.bool(forKey: SirenSettings.proUnlocked)
  private(set) var product: Product?
  private(set) var isLoadingProduct = false
  private(set) var isBusy = false
  /// Shown under the buttons: a failed purchase, or one waiting for Ask to Buy.
  var message: String?

  private var updates: Task<Void, Never>?

  private init() {
    #if DEBUG
    // SIREN: -SirenScreenshotPro YES unlocks Pro for App Store screenshots, without storing it
    if SirenScreenshotMode.unlocksPro { isUnlocked = true }
    #endif
  }

  /// Checks the purchase and listens for ones made elsewhere: another device, a family member,
  /// an approved Ask to Buy, or a refund. Call once at launch.
  func start() {
    guard updates == nil else { return }
    updates = Task {
      for await result in Transaction.updates {
        if case .verified(let transaction) = result { await transaction.finish() }
        await self.refresh()
      }
    }
    Task { await refresh() }
  }

  func refresh() async {
    var owned = false
    for await result in Transaction.currentEntitlements {
      if case .verified(let transaction) = result, transaction.productID == Self.productID,
        transaction.revocationDate == nil
      {
        owned = true
      }
    }
    set(owned)
  }

  func loadProduct() async {
    guard product == nil, !isLoadingProduct else { return }
    isLoadingProduct = true
    defer { isLoadingProduct = false }
    product = try? await Product.products(for: [Self.productID]).first
  }

  /// Buys through SwiftUI's `purchase` action, which knows the window to show the sheet over.
  func buy(with purchase: PurchaseAction) async {
    guard let product, !isBusy else { return }
    isBusy = true
    defer { isBusy = false }
    message = nil
    do {
      switch try await purchase(product) {
      case .success(.verified(let transaction)):
        await transaction.finish()
        await refresh()
      case .success(.unverified):
        message = String(localized: "The App Store couldn't confirm this purchase. Try Restore Purchases.")
      case .pending:
        message = String(localized: "Waiting for approval. Pro turns on when it's approved.")
      case .userCancelled:
        break
      @unknown default:
        break
      }
    } catch {
      message = error.localizedDescription
    }
  }

  func restore() async {
    guard !isBusy else { return }
    isBusy = true
    defer { isBusy = false }
    message = nil
    do {
      try await AppStore.sync()
      await refresh()
      if !isUnlocked { message = String(localized: "No Siren Pro purchase on this Apple Account.") }
    } catch StoreKitError.userCancelled {
    } catch {
      message = error.localizedDescription
    }
  }

  private func set(_ owned: Bool) {
    #if DEBUG
    if SirenScreenshotMode.unlocksPro { return }  // SIREN: screenshots keep Pro on
    #endif
    guard owned != isUnlocked else { return }
    isUnlocked = owned
    UserDefaults.standard.set(owned, forKey: SirenSettings.proUnlocked)
    // ReadMeABook connects only with Pro.
    SirenRequests.shared.sync()
    if owned { Task { await SirenRequests.shared.refresh() } }
  }
}

/// `content` with Pro; without it, what Pro adds and the button to buy it. As the root of a
/// sheet, the pitch brings its own Close.
struct SirenProGate<Content: View>: View {
  var inSheet = false
  @ViewBuilder var content: () -> Content

  @State private var pro = SirenPro.shared
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    if pro.isUnlocked {
      content()
    } else if inSheet {
      NavigationStack {
        SirenProPitch()
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button("Close") { dismiss() }
            }
          }
      }
      .tint(SirenTheme.tint)
    } else {
      SirenProPitch()
    }
  }
}

/// What Pro adds, the price, and Restore Purchases.
struct SirenProPitch: View {
  @State private var pro = SirenPro.shared
  @Environment(\.purchase) private var purchase

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        VStack(alignment: .leading, spacing: 6) {
          Text("Siren Pro")
            .font(SirenType.display(.largeTitle))
            .foregroundStyle(SirenTheme.ink)
          Text("For a household that shares one server. Buy it once and everyone in your Family Sharing group has it.")
            .font(.subheadline)
            .foregroundStyle(SirenTheme.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }

        VStack(alignment: .leading, spacing: 16) {
          feature(
            "paperplane",
            "Send a book",
            "Put a book on someone's Home, and see when they start it and finish it."
          )
          feature(
            "person.2",
            "Profiles",
            "Everyone's sign-in on one device, with Face ID and a kids profile."
          )
          feature(
            "tray.and.arrow.down",
            "Book requests",
            "Request a book you don't have through ReadMeABook and see when it arrives."
          )
          feature(
            "sparkles",
            "Recommendations",
            "Picks from books you liked, highly rated books you haven't started, and what's coming in your series."
          )
          feature(
            "wrench.and.screwdriver",
            "Server admin and invites",
            "Users, libraries, backups and chapter names, and a QR code that signs someone in."
          )
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SirenTheme.raised, in: RoundedRectangle(cornerRadius: SirenTheme.rowRadius))

        VStack(spacing: 12) {
          Button {
            Task { await pro.buy(with: purchase) }
          } label: {
            Group {
              if pro.isBusy {
                ProgressView().tint(SirenTheme.onTint)
              } else if let price = displayPrice {
                Text("Unlock for \(price)")
              } else {
                Text("Unlock")
              }
            }
            .font(.headline)
            .foregroundStyle(SirenTheme.onTint)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(SirenTheme.tint, in: RoundedRectangle(cornerRadius: SirenTheme.rowRadius))
          }
          .buttonStyle(.plain)
          .disabled(displayPrice == nil || pro.isBusy)

          if displayPrice == nil, !pro.isLoadingProduct {
            Button("The App Store didn't answer. Try Again") {
              Task { await pro.loadProduct() }
            }
            .font(.footnote)
          }

          Button("Restore Purchases") {
            Task { await pro.restore() }
          }
          .font(.subheadline.weight(.semibold))
          .disabled(pro.isBusy)

          if let message = pro.message {
            Text(message)
              .font(.footnote)
              .foregroundStyle(SirenTheme.secondary)
              .multilineTextAlignment(.center)
          }
        }

        Text("Playing, downloads, sync, CarPlay and Apple Watch are free without Pro.")
          .font(.footnote)
          .foregroundStyle(SirenTheme.secondary)
          .frame(maxWidth: .infinity)
          .multilineTextAlignment(.center)
      }
      .padding(20)
      .frame(maxWidth: 560)
      .frame(maxWidth: .infinity)
    }
    .background(SirenTheme.ground)
    .navigationBarTitleDisplayMode(.inline)
    .task { await pro.loadProduct() }
  }

  private var displayPrice: String? {
    #if DEBUG
    // `-SirenDemoPrice $9.99` for screenshots, where the simulator has no App Store.
    if let price = UserDefaults.standard.string(forKey: "SirenDemoPrice") { return price }
    #endif
    return pro.product?.displayPrice
  }

  private func feature(_ symbol: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 14) {
      Image(systemName: symbol)
        .font(.body.weight(.semibold))
        .foregroundStyle(SirenTheme.tint)
        .frame(width: 24)
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.headline)
          .foregroundStyle(SirenTheme.ink)
        Text(detail)
          .font(.subheadline)
          .foregroundStyle(SirenTheme.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}
