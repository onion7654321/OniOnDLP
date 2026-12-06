# OniOnDLP

<img src="assets/logo.png" width="80" alt="OniOnDLP icon">

A little desktop downloader for yt-dlp. I wanted a simple way to paste a bunch of links and download them without having to type commands every time.

Built with Python and Flet.

## What it can do

- Video, audio, playlist and live stream downloads in one queue
- Different formats and quality settings for each item, or for the whole batch
- Rename files and playlist folders
- Trim, preview, stop, resume and cancel downloads
- Download history, compact view and light/dark themes
- Check for app and tool updates

## Download

Get a build from the [Releases](https://github.com/onion7654321/OniOnDLP/releases) page once one is published. Windows x64 is the main target. Linux and macOS builds are experimental.

## Run from source

On Windows, install Python 3.12, then run these in the project folder:

```cmd
setup.bat
run.bat
```

If you want the Inter font, put your local `Font.zip` in the folder before running setup. Otherwise the app uses the default font if Inter is unavailable.

You may also need yt-dlp, FFmpeg and Deno. Missing tools can be installed through the app or configured in Settings.

For building and other platforms, see [BUILDING.md](BUILDING.md).

## Notes

This is still a work in progress. Some links or extractors might not work properly. If you find a bug, feel free to open an issue with the platform, app version and error message. Please remove any private URLs or tokens before posting logs.

Use it only for media you have permission to download.

## License

No source-code license has been chosen yet. Third-party libraries and assets have their own licenses.

Thanks to the [yt-dlp](https://github.com/yt-dlp/yt-dlp), [Flet](https://github.com/flet-dev/flet) and [FFmpeg](https://ffmpeg.org/) projects.
