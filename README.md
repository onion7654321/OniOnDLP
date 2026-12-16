# OniOnDLP

<img src="assets/logo.png" width="80" alt="OniOnDLP icon">

A desktop downloader for yt-dlp on Windows, macOS and Linux. Paste a link, choose a format and save the file. It also handles batches if you have a list of links.

The interface is built with Flutter. A Rust worker runs yt-dlp and handles downloads, settings and history.

## Download

Look for a Flutter + Rust release for your platform on [GitHub Releases](https://github.com/onion7654321/OniOnDLP/releases). Flutter + Rust preview builds are also available as artifacts under [GitHub Actions](https://github.com/onion7654321/OniOnDLP/actions/workflows/native.yml).

- **Windows x64** — extract the ZIP, then run `oniondlp.exe` from the `Release` folder.
- **macOS** — extract the ZIP and open the app. There are separate builds for Intel and Apple Silicon.
- **Linux x64** — extract the tar.gz and run `oniondlp` from the bundle. See the [build notes](native/README.md) for system dependencies.

Keep the files in the bundle together. If a media tool is missing, check **Settings → Tools & updates**.

## What it does

- Download video, audio, playlists and supported live streams from links.
- Choose the format and quality per item or for a batch.
- Set a filename and cut range before downloading.
- Preview supported videos, copy the playback timestamp and browse download history.

Supported sources include YouTube, X, Facebook, SoundCloud audio and Niconico. Some links depend on what yt-dlp can access.

## Build from source

Install Flutter and stable Rust, then run this from the repository root on the OS you want to build for.

```sh
dart native/build.dart
```

See the [build notes](native/README.md) for Flutter version, platform dependencies and local development. The desktop UI is in `native/desktop` and the worker is in `native/core`.

The Python/Flet version is kept in the repo for reference. Its old packaging instructions are in [BUILDING.md](BUILDING.md).

## Contributing

Small fixes and bug reports are welcome. Include your OS, the app version and steps to reproduce. Remove private links and cookies from logs. See [CONTRIBUTING.md](CONTRIBUTING.md) for checks.

OniOnDLP is under the [MIT License](LICENSE).
