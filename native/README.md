# Build OniOnDLP

The Flutter desktop application uses the same Inter fonts, header artwork, and light and dark palettes as the Flet application. A Rust worker runs yt-dlp, discovers FFmpeg and FFprobe, handles progress and download controls, and reads and writes the existing settings JSON and SQLite history.

Downloads are available for YouTube, X, Facebook, SoundCloud audio, and Niconico through yt-dlp. The preview includes link import, metadata, format and quality selection, batch filters, cuts, per-item and global stop/resume/cancel, filename selection, and the download history. The source account or network can affect metadata and download availability.

## Build

Install Flutter 3.50.3 and stable Rust. Build on the intended desktop operating system. Windows needs Visual Studio C++ desktop tooling, macOS needs Xcode, and Linux needs CMake, Ninja, Clang, pkg-config, GTK 3, libmpv, and WebKitGTK 4.1 development headers.

Run from the repository root:

```sh
dart native/build.dart
```

Run the app from its complete output bundle. Add yt-dlp, FFmpeg and FFprobe to PATH or choose the tools folder in Settings. Put FFprobe beside FFmpeg. Set the Deno path when YouTube requires a JavaScript runtime. The core executable is included in the desktop bundle. OniOnDLP can prepare missing media tools using the updater below. The Linux preview player uses your distribution’s libmpv runtime package.

Checks:

```sh
cargo test --locked --manifest-path native/core/Cargo.toml
cd native/desktop
flutter pub get
flutter analyze
flutter test
```

In Flutter development mode, set `ONIONDLP_CORE` to the absolute path of the built worker before running `flutter run`.

## Preview and updates

Enable **Settings → Video playback**. YouTube links use the embedded YouTube player, including its volume, speed, and quality controls. Windows uses the WebView2 runtime, and Linux uses WebKitGTK 4.1. Other sources use the local player. If the YouTube embed fails, the app can open a downloaded file or available stream in the local player. Use **Copy timestamp** to copy the current playback time in HH:MM:SS.

With startup checks enabled, OniOnDLP checks published versions for the app, yt-dlp, FFmpeg, FFprobe, and Deno. Tool packages with a published SHA-256 digest are downloaded and prepared in the background. Click **Update** next to **Downloads** to activate the prepared tools. FFmpeg and FFprobe are installed together. Tool packages are stored in OniOnDLP's data folder. Existing downloads can continue using the tool paths they opened with.

The tool updater uses the yt-dlp and Deno release repositories, BtbN for FFmpeg on Windows and Linux, and binmgr for FFmpeg on macOS. **Settings → Tools & updates** shows the detected versions and download status. App releases can be opened from Settings.

Filename editing sets the next output name. Renaming existing downloaded files and automatic installation of app releases are outside the current build.
