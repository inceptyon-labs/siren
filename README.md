<p align="center"><img src=".github/logo.png" width="128" alt="Siren icon"></p>

# Siren

An Audiobookshelf client for iPhone, iPad and Apple Watch, for a household that shares one server. It plays, downloads and syncs books from your own Audiobookshelf server, and has a reader for the ebooks on it (EPUB, PDF and CBZ comics). It also requests books you don't have and shows when they arrive, sends a book to someone in your house, and suggests what to listen to next.

Siren is on the App Store as [Siren Audiobooks](https://apps.apple.com/us/app/siren-audiobooks/id6838914918). Support and the privacy policy are at [inceptyon.io/siren](https://inceptyon.io/siren/support).

## Status

Released on the App Store. Siren's own screens are in `Siren/Siren/SirenUI/` and run against a real server; podcast libraries still use the inherited screens. Siren is free, and Siren Pro, a one-time purchase shared through Family Sharing, unlocks the household features: Send, profiles, book requests, recommendations, and server admin and invites.

## Requirements

An [Audiobookshelf](https://www.audiobookshelf.org) server. iOS and iPadOS 17 or later, watchOS 10 or later.

## Build it

Xcode 27.1 or later (the project uses Xcode 27's project format and the iOS 27.1 SDK). Open `Siren/Siren.xcodeproj` and run the `Siren` scheme. Signing uses the Inceptyon Labs team from `Siren/Signing.xcconfig`; put your own team in `Siren/Local.xcconfig` (copy `Local.xcconfig.example`) to build elsewhere.

Debug runs from Xcode use `Siren/Siren.storekit`, so Siren Pro purchases there are local test purchases.

In Debug builds, the demo screens open with a launch argument: `-SirenDemo home` (also `home-sarah`, `household`, `invite`, `library`, `book`, `send`, `request`, `car`, `player-cover`, `player-map`, `player-voice`, `settings`, `settings-art`, `live-home`, `tour`, `tour-covers`, `tour-player`, `pro`). Release builds don't include them.

Signing in with OpenID Connect needs `siren://oauth` in the server's **Allowed Mobile Redirect URIs** (Settings → Authentication).

## Layout

- `Siren/`: the Xcode project, with the app, Watch app, widget and Apple TV targets.
- `Siren/Siren/SirenUI/`: Siren's new screens.
- `SirenKit/`: Siren's own logic (ReadMeABook, Audible catalog, server admin, household, recommendations).
- `API/`, `Models/`, `PlayerIntents/`: packages Siren inherited from the client it was forked from.
- `design/`: logo sources and the progress-art prototypes.

## Contributing

Issues and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) first: pull requests need the [contributor agreement](CLA.md) line.

## License

Siren started as a fork of an open-source Audiobookshelf client, and uses two licenses:

- **MPL-2.0** ([LICENSE](LICENSE)): every file Siren inherited, Siren's changes to those files included. That's everything not listed below.
- **AGPL-3.0** ([LICENSE-AGPL](LICENSE-AGPL)), copyright Inceptyon Labs LLC: Siren's own code in `Siren/Siren/SirenUI/`, `SirenKit/`, `scripts/` and `design/prototypes/`.

The Siren name, icon and logo are not covered by either license: see [TRADEMARKS.md](TRADEMARKS.md).

Siren is not affiliated with the Audiobookshelf project.
