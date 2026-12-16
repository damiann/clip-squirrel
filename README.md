# Clip Squirrel

My goal was to create a simple, offline-only macOS menu bar clipboard history app, with a squirrel outline in the menu bar. It keeps the 30 most recent text and rich-text clips on this Mac.

## Features

- Open a small picker beside the pointer with Command-Shift-V.
- Select a clip to copy it to the system clipboard, then use Command-V to paste.
- Normal Command-C and Command-V behavior remains unchanged.
- Store plain text, RTF, RTFD, and HTML clipboard representations.
- Encrypt saved clip contents with AES-GCM; keep the encryption key in the macOS Keychain.
- Search, deduplicate, and clear clipboard history.
- Optionally start at login, and quit from Settings.
- No network connections or cloud synchronization.

## Requirements

- The newest macOS release supported by this project (macOS 27 or newer for the current source).
- Swift 6 toolchain. Xcode is recommended for app signing and distribution.

macOS may display a system privacy prompt when the app reads the clipboard. Allow access for history capture to work.

## Run from source

    swift run

## Build a menu bar app bundle

    ./Scripts/build-app.sh
    open "dist/Clip Squirrel.app"

The generated app bundle is unsigned. For distribution, sign and notarize it with your Apple Developer account.

## Local data

Encrypted clip records are stored at:

    ~/Library/Application Support/LocalClipboardManager/clips.json

The AES-256 key is stored in the current user's Keychain and marked for this device. Deleting the key makes existing history unreadable. Use Settings → Clear clipboard history to remove saved clips from the app.

## License

MIT. See LICENSE.
