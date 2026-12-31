# Changelog

All notable changes to Siren are recorded here. Siren forked from upstream commit `1603bd1`; earlier history is upstream's.

## [Unreleased]

## [1.0.6] - 2026-12-30

### Changed
- When you're streaming a book, the Trim Silence menu says it only works on downloaded books and has a Download button. Trimming starts when the download finishes, without restarting the book

### Fixed
- The Trim Silence menu shows how much time it has saved, and says when it trims less because Voice Boost or the Equalizer is on. Those lines were missing
- While a book plays or downloads, the player's ⋯ menu no longer ignores some taps
- Trim Silence cuts each pause at the right moment instead of up to 0.05 s late, so pauses come out shorter and more even. At faster speeds, Strong no longer skips some pauses at random
- A PDF no longer loses your place on the server when you reopen it or turn your iPhone or iPad
- The ebook of an audiobook you've finished opens at the beginning, not the end, if you haven't started reading it

## [1.0.5] - 2026-12-29

### Fixed
- Trim Silence shortens more pauses when you listen faster than 1×. Normal could leave every pause alone at 1.8×

## [1.0.4] - 2026-12-27

### Added
- Popular Audiobooks, in Search: the top 50 right now, overall or in 18 genres, from Apple Books' lists with Audible's ratings. With ReadMeABook connected, request one from the list; books you have open from it. For a book Audible sells under another title, Find searches for it, and the one you request takes its place on the list
- Already Read: press and hold a book in Popular Audiobooks, Search › Request, Home's recommendations or a book's series list to mark one you read somewhere else. Its cover turns full color, it says Read instead of Request, it's no longer recommended, and Next in Series skips it. Each profile has its own marks, kept in iCloud. They don't change anything on Audiobookshelf
- In Popular Audiobooks, the covers of books in your library are inked in as far as you've listened
- Address in Use, on a server's Alternative URL screen, chooses which of its two addresses Siren uses
- Without Siren Pro, Home shows the first three "Because you liked" picks from your own library

### Changed
- Ink in as you listen draws covers much better: titles and authors are readable, artwork is drawn in cleaner pen lines with shading, and the large covers on Home, in the player and on a book's page are sharper
- Covers show their color, over a faint gray picture, while their drawing is made
- Search › Request has larger covers, with each book's rating and Request button on one line
- If your server's main address is HTTPS and its alternative is HTTP, Siren no longer switches to the alternative by itself. To allow it, open the server under Connections › Alternative URL and turn on Switch Automatically
- Connections, under your profile on Home, lists every server Siren uses with its status: Audiobookshelf, ReadMeABook and Athena. It replaces Servers and Book Requests in that menu

### Fixed
- Library no longer shakes while you scroll a list just longer than the screen, and its title no longer slides under the Books, Series, Authors and Playlists menu. The title is now the small one at the top
- The icons in Home's profile menu are visible over dark covers
- Athena's suggestions show the book with the exact title, not another that starts the same way (*Dune Messiah* for *Dune*)
- In Search › Request, a book you've already requested shows where the request stands again, in a row of normal height
- A kids profile can no longer request books from Search. Requests were already off everywhere else in one
- Reading progress and finished marks made offline are sent to the server when you're back online. The next refresh of Home used to delete them if the book had no progress on the server yet
- Listening time no longer gets stuck on the device after you switch from one streamed book to another
- When the device can't save, such as when its storage is full, Siren says your place wasn't saved on it and still sends it to the server. Opening a book then no longer crashes the app
- Switching accounts under Connections, or opening an invite link, while a book is playing saves your place to your own account, not the one you switch to
- Switching profiles while something is still loading, downloading or syncing no longer mixes one profile's progress, bookmarks or downloads into the other's
- When Siren reconnects to a stream that failed, the book goes on playing instead of staying paused
- When a stream runs out of audio, such as in a dead zone, the book plays on by itself once 10 seconds have loaded, instead of staying paused until you tap Play. The play button shows the wait, and a tap on it pauses. After two minutes without enough audio, Siren pauses and says so
- Canceling a download no longer stops another profile's download of the same book
- Switching profiles while Apple Watch is refreshing no longer sends it the other profile's books
- One server's custom headers are no longer sent to another when you switch profiles while a book's page is loading
- Closing a book while it's still opening no longer stops its reading progress from following the narration
- Storage's Audiobooks & Ebooks size counts only the books, not Siren's own data
- Books only another profile has downloaded no longer show as downloaded
- Listening and bookmarks made on Apple Watch go to the profile that made them, and each profile keeps its own place there. Listening on the Watch is kept until the server has it
- Finished marks and ebook progress made offline also reach the server for books you'd already started
- A smart playlist saved to the server gains and loses books as its rules match, instead of failing to update
- When a list, a stats screen, or CarPlay's library, collections or playlists can't load, Siren says so instead of showing it empty. On iPhone and iPad there's a Try Again button. A failed refresh keeps what was on screen
- Siren tells you when marking a book finished, resetting its progress, setting an alarm, saving a backup schedule or adding Book Requests from an invite fails
- Podcast pages no longer have a Download All button that did nothing
- Installing Siren again after deleting it no longer signs you in to the old accounts
- File names sent by a server can't make Siren write or delete files outside a book's own folder
- Bookmark notes are left out of the debug log
- VoiceOver names and works more of the player, equalizer, ebook reader, book pages and the Watch app, including sliders you can adjust
- Home and Library stay smooth while books download and progress syncs

## [1.0.2] - 2026-12-19

### Fixed
- Dragging the player's scrubber seeks again, and the times no longer freeze after a drag

## [1.0.1] - 2026-12-12

### Added
- Trim Silence has a Strong level, which cuts pauses to about 0.4 s and trims pauses from 0.6 s

### Changed
- Trim Silence on Normal leaves pauses about 0.6 s long instead of 0.75 s
- The Trim Silence menu says it trims less while Voice Boost or the Equalizer is on

## [1.0] - 2026-12-01

### Added
- Siren asks each profile before it shares anything with Athena, after showing what it would share and which AI service Athena uses, when Athena says. It asks again if the address or AI service changes. Kids profiles never share. An invite that adds Athena says so
- Siren Pro, a one-time purchase shared through Family Sharing, for Send, profiles, book requests, recommendations, and server admin and invites
- Privacy manifests for the app, the Watch app and the widgets
- iPhone Duo: partly folded, the player, car mode and the top of Home stay clear of the fold
- iPhone Duo: fully open, the player puts larger art beside the controls, and Home starts at the top of the screen

### Changed
- Siren's name, icon and alternate icons replace the inherited ones
- The home screen shows "Siren Books" ("Siren" is taken on the App Store); Siri still answers to "Siren"
- Links in Settings go to Siren's support page, email and privacy policy
- Settings links to Siren's source code on GitHub
- Siren stops asking Audible for a day if Audible refuses its requests or has server errors 5 times in a row
- Sign-in with OpenID Connect uses `siren://oauth`

### Fixed
- With larger text, the player's cover shrinks so its bottom row of buttons fits, and the player scrolls if that isn't enough
- The NFC prompt says what Siren uses it for
- Covers no longer stay blank when another part of the screen loads them first, as on Home's goal card
- Library shows its title again
- On iPhone, including iPhone Duo, Search always shows its search field
- Home uses one column when two don't fit, as on iPhone Duo in portrait, so nothing runs off the screen
- On iPhone, the status bar text over Home's cover is white, and the profile button keeps its color
- On iPhone Duo's outer display, the status bar beside Home's cover is readable, and the profile button is in the side bar
- The welcome tour's covers fit on narrow screens

### Removed
- Demo screens from release builds
- Tip jar
