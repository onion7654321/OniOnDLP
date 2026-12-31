# OniOnDLP 0.2.0-dev.12

- Ignore the legacy managed FFmpeg package on macOS; check and cache supported audio encoders on every desktop platform.
- Keep downloaded files accessible if replacement fails; use unique temporary files for settings and tool state.
- Limit filenames by UTF-8 bytes and match queue collision checks to the Rust core.
- Save settings when leaving fields, keep detected tool paths as hints, and ignore stale update results.
- Forward safe HTTP headers for separate preview audio, synchronize cut fields, preserve link editor selection, and clear disabled previews.
- Run Rust formatting, Clippy, tests and Flutter checks in desktop CI.

Thanks to [SadeeshaJayaweera](https://github.com/SadeeshaJayaweera) for reporting issues #3–#13 and contributing PRs #14–#24.

# OniOnDLP 0.2.0-dev.11

- Prefer Homebrew FFmpeg on macOS, including the full codec build.
- Stop offering the incomplete macOS FFmpeg package.
- Check audio encoder availability before downloading on macOS.

# OniOnDLP 0.1.1

- Fix HTTPS certificate verification for app and tool updates, especially on macOS.

# OniOnDLP 0.1

- First public open-source release for Windows, Linux and macOS.
- Unified video, audio, playlist and stream downloads, batch options, history and clipboard support.

## Development history

# OniOnDLP 2.14.5

- Only show the batch Download button in All mode.
- Give the batch rows more room and label single SoundCloud tracks as audio.
- Add a Windows clipboard history fallback for focused link editors.

# OniOnDLP 2.14.4

- Let batch checkboxes size themselves naturally in a horizontal row.
- Use a settings icon for download options.

# OniOnDLP 2.14.3

- Use native text field menus and keyboard paste without clipboard interception.
- Smaller Inter labels for batch filters.
- Move the red remove button to the right of the collapse button.

# OniOnDLP 2.14.2

- Compact media cards and align link type filters.
- Add Copy/Paste to the link editors.
- Match card actions to the current theme.

# OniOnDLP 2.14.1

- Updated header branding, card actions and batch labels.

# OniOnDLP 2.14.0

- Redesigned downloads and unified automatic media detection.
- Playlist folders, batch filtering, Inter, compact actions, and reduced UI updates.

- Renamed package outputs and configured the new release repository.
- Added setup/run/build scripts and a local font importer.

## 2.13.2
- Deferred startup update checks and lazy history initialization.

## 2.13.1
- Updated application icons.

## 2.13.0
- Native packaging entry point and project metadata in pyproject.toml.
- Windows installer/portable, Linux AppImage/DEB/tar.gz, and macOS DMG build configuration.
- Automated draft releases, version checks, SHA-256 checksums, and source CI.
- GitHub Releases update discovery with manual installation.

## 2.12.0
- Experimental Linux and macOS support; platform-aware tool discovery and updates.

## 2.11.6
- Validate downloaded file existence before opening its folder.
