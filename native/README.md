# OniOnDLP desktop preview

The Flutter desktop application uses the same Inter fonts, header artwork, and light and dark palettes as the Flet application. A Rust worker runs yt-dlp, discovers FFmpeg and FFprobe, handles progress and download controls, and reads and writes the existing settings JSON and SQLite history.

Downloads are available for YouTube, X, Facebook, SoundCloud audio, and Niconico through yt-dlp. The preview includes link import, metadata, format and quality selection, batch filters, cuts, per-item and global stop/resume/cancel, filename selection, and the download history. The source account or network can affect metadata and download availability.

## Build

Install Flutter 3.50.3 and stable Rust. Build on the intended desktop operating system. Windows needs Visual Studio C++ desktop tooling, macOS needs Xcode, and Linux needs CMake, Ninja, Clang, pkg-config, and GTK 3 development headers.

Run from the repository root:

```sh
dart native/build.dart
```

Run the app from its complete output bundle. Add yt-dlp, FFmpeg and FFprobe to PATH or choose the tools folder in Settings. Put FFprobe beside FFmpeg. Set the Deno path when YouTube requires a JavaScript runtime. The core executable is included in the desktop bundle. The external media tools are installed separately.

Checks:

```sh
cargo test --locked --manifest-path native/core/Cargo.toml
cd native/desktop
flutter pub get
flutter analyze
flutter test
```

In Flutter development mode, set `ONIONDLP_CORE` to the absolute path of the built worker before running `flutter run`.

## Preview differences

Use **Settings → App updates → Check for updates** to check published OniOnDLP releases and open a newer release in your browser.

Preview playback opens in the system handler. Filename editing sets the next output name. In-app video playback with current-position timestamp copying, renaming existing downloaded files, automatic tool and app updates, and shutdown on completion are pending.
