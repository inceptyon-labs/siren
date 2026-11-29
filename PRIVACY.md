# Siren Privacy Policy

**Last updated: November 28, 2026**

Siren is an app for listening to audiobooks from your own Audiobookshelf server. It is made by Inceptyon Labs LLC. Siren sends nothing to Inceptyon Labs: no analytics, no ads, no tracking, and no account with us.

## What Siren stores, and where

- **Your server details.** The server address and your sign-in token are stored in the iOS Keychain on your device.
- **Downloads and progress.** Books you download, your listening progress, bookmarks and settings are stored on your device. Progress and bookmarks also sync to your Audiobookshelf server, which you control.
- **Settings sync.** Your smart playlists sync between your devices through your iCloud account. If you turn on iCloud sync in Settings, your preferences sync the same way. Inceptyon Labs can't read either.
- **Apple Watch.** Your iPhone shares your server sign-in and playback state with your Apple Watch directly, not through any server of ours.
- **Crash logs.** If Siren crashes, the report is written to the app's log on your device. It is never sent anywhere.

## Who Siren talks to

- **Your Audiobookshelf server**, at the address you enter, to browse, stream, download and sync. What your server does with that data is up to you and your server's settings.
- **Audible's public catalog**, for ratings, "more like this" picks and the rest of a series. Siren looks books up by their Audible ID (ASIN), without signing in to anything. Audible sees those IDs and your IP address, not your account or your server. Covers for books from Audible load from Amazon's image servers.
- **ReadMeABook**, if you connect it under Book Requests, at the address you enter, to search for and request books.
- **Athena**, if you connect it under Book Requests, at the address you enter. Athena is a server you or your household run yourselves ([github.com/inceptyon-labs/athena](https://github.com/inceptyon-labs/athena)) that picks your next books. Siren sends it your library's titles, authors, narrators, series, genres and lengths, which books you liked, finished or are listening to, and your Audiobookshelf sign-in so Athena can check it with your server. Athena passes that to the AI service set up by whoever runs it.
- **The App Store**, for Siren Pro. The purchase goes through Apple, and Apple handles the payment. Siren reads only whether your Apple Account owns Siren Pro, from StoreKit on your device. Inceptyon Labs receives no payment details or personal information from it.

## Camera, speech and notifications

- **Page Match** uses the camera, or a photo you pick, to read a page of your printed book and find that spot in the audiobook. The text is recognized on your device; no photo is saved or sent.
- **Read Along** and Page Match transcribe the audiobook with Apple's on-device speech models. No audio or text leaves your device. iOS may download a speech model for the book's language.
- **Notifications** are used for alarm alerts only.

## Your choices

You can delete downloads and stored data in Settings, sign out of a server, or delete the app to remove everything it stored on your device.

## Children

Siren is for general audiences and collects no personal information from anyone, including children.

## Changes

If this policy changes, the date at the top changes with it.

## Contact

support@inceptyon.io
