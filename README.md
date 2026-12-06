# OniOnDLP

<img src="assets/logo.png" width="80" alt="OniOnDLP icon">

A free, open-source desktop downloader for yt-dlp, built for Windows, Linux and macOS. I wanted a simple way to paste a bunch of links and download them without having to type commands every time.

Built with Python and Flet.

## What it can do

- Video, audio, playlist and live stream downloads in one queue
- Different formats and quality settings for each item, or for the whole batch
- Rename files and playlist folders
- Trim, preview, stop, resume and cancel downloads
- Download history, compact view and light/dark themes
- Check for app and tool updates

## Download

Get a build from the [Releases](https://github.com/onion7654321/OniOnDLP/releases) page once one is published. The build workflow targets these platforms:

| Platform | Packages |
| --- | --- |
| Windows x64 | Installer, portable ZIP |
| Linux x64 | AppImage, DEB, tar.gz |
| macOS Intel / Apple Silicon | DMG |

Not all builds have been tested on real machines yet. Please report platform-specific issues.

## Run from source

Install Python 3.12 and run these commands from the project folder.

Windows (Command Prompt):

```cmd
py -3.12 -m venv .venv
.venv\Scripts\activate
python -m pip install -r requirements.txt
python main.py
```

Linux and macOS:

```sh
python3.12 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
python main.py
```

Inter fonts are included in `assets/fonts/`. Missing yt-dlp, FFmpeg and Deno tools can be installed through the app or configured in Settings.

See [BUILDING.md](BUILDING.md) for system dependencies and packaging.

## Notes

This is still a work in progress. Some links or extractors might not work properly. If you find a bug, feel free to open an issue with the platform, app version and error message. Please remove any private URLs or tokens before posting logs.

Use it only for media you have permission to download.

## Contributing

Bug reports and pull requests are welcome, especially fixes for Linux and macOS. Keep changes small if possible and mention which OS you tested on. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

The original OniOnDLP source code is available under the [MIT License](LICENSE). Third-party libraries, tools and assets keep their own licenses, including Inter (SIL Open Font License).

Thanks to the [yt-dlp](https://github.com/yt-dlp/yt-dlp), [Flet](https://github.com/flet-dev/flet) and [FFmpeg](https://ffmpeg.org/) projects.
