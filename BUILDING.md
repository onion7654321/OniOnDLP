# Building OniOnDLP

## Development

Use Python 3.12 (supported: 3.11–3.13). On Windows run `setup.bat`, then `run.bat`. On other systems create a venv, activate it and install `.[build,dev]` using pip. Run `python main.py`.

To use the supplied Inter font, copy your original `Font.zip` into the project and run `python scripts/import_fonts.py Font.zip`. The three font assets are optional at runtime. For a GitHub Actions build with Inter, include the three imported assets under `assets/fonts/` in your own repo together with the OFL notice before pushing. Otherwise CI builds will use the default font. No font binaries are included in this source ZIP.

```sh
python -m unittest discover -s tests -q
```

## Package

Windows x64 requires Inno Setup 6/7. Run `build.bat` or `python scripts/build.py --clean`. This deletes generated build/, dist/ and release/ folders, not application data or code. Without `--clean`, `--package-only` can package an existing onedir build. The installer and portable ZIP go to `release/`.

Linux x64: install libgtk-3-0, libmpv1, libsecret-1-0, ffmpeg, desktop-file-utils, dpkg-deb and appimagetool. The AppImage still requires host desktop/multimedia libraries. macOS: Xcode command-line tools and FFmpeg, e.g. via Homebrew. Build on each target OS and architecture with `python scripts/build.py --clean`. External downloader tools are not bundled.

The regular Flet Pack method may still launch a separate `flet.exe` client. `python scripts/build_native_windows.py` is an experimental alternative requiring Visual Studio C++ desktop tools and the Flet/Flutter toolchain. Test the resulting native executable before switching the release pipeline.

## Performance

Measure actual Windows behavior after packaging. Close existing instances and compare old/new builds on the same machine:

```powershell
powershell -NoProfile -File scripts\profile_windows.ps1 -Exe dist\OniOnDLP\OniOnDLP.exe
```

The script reports time to first window, process-tree working set and approximate idle CPU. Repeat 3–5 times. Working set is not unique private RAM; first-window time is not exact first paint. Lower download concurrency can reduce CPU at the cost of throughput.

## GitHub Actions

`Source checks` runs checks on push and PR. `Desktop distribution` builds Windows x64, Linux x64, macOS Intel and ARM64 on manual dispatch or a version tag. Tag builds create a draft release with SHA256SUMS.txt. Check package output and run smoke tests before publishing. No signing or notarization is configured.

The default update endpoint is `onion7654321/OniOnDLP`. If you name your new repo differently, change `APP_REPOSITORY` in `app/core.py`, the project and installer links, and Linux packaging metadata. For local tests the `ONIONDLP_REPOSITORY` environment variable can override the endpoint. A repo without a release returns no app update. Installers are checksum-verified and never executed automatically; this does not provide publisher authentication.

Test launch, mixed URLs, rename, playlist folders, batch filters, pause/resume/cancel, preview, history, themes, tool installation and actual memory/CPU before releasing. The old AppData/Vocaflop folder is intentionally reused to preserve settings and history. Windows installer retains the prior AppId for upgrade compatibility.
