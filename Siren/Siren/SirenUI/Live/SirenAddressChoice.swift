import API
import SwiftUI

/// Which of a server's two addresses Siren uses, on the Alternative URL screen once one is saved.
/// An HTTP alternative to an HTTPS main address also gets a switch, off by default, that lets Siren
/// change to it by itself (`Server.allowsHTTPFallback`).
struct SirenAddressChoice: View {
  let server: Server

  private var authentication: AuthenticationService { Audiobookshelf.shared.authentication }

  var body: some View {
    if let alternative = server.alternativeURL {
      Section {
        Picker(
          "Address in Use",
          selection: Binding(
            get: { server.isUsingAlternativeURL },
            set: { authentication.setUsingAlternativeURL(server.id, isUsing: $0) }
          )
        ) {
          Text(verbatim: server.baseURL.absoluteString).tag(false)
          Text(verbatim: alternative.absoluteString).tag(true)
        }
        .pickerStyle(.inline)
        .labelsHidden()
      } header: {
        Text("Address in Use")
      }

      if server.isAlternativeLessSecure {
        Section {
          Toggle(
            "Switch Automatically",
            isOn: Binding(
              get: { server.allowsHTTPFallback },
              set: { authentication.setAllowsHTTPFallback(server.id, allows: $0) }
            )
          )
        } footer: {
          Text(
            "Uses the alternative URL when the main one can't be reached. It isn't encrypted, so on another Wi-Fi network a device with the same address could get your sign-in."
          )
        }
      }
    }
  }
}
