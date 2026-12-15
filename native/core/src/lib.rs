use url::Url;

pub const VIDEO_FORMATS: &[&str] = &["mp4", "mkv", "webm", "mov", "avi"];
pub const AUDIO_FORMATS: &[&str] = &["mp3", "m4a", "aac", "opus", "ogg", "wav", "flac"];

pub fn quality_choices(kind: &str, resolutions: &[u32]) -> Vec<u32> {
    match kind {
        "wav" | "flac" => vec![0],
        "opus" => vec![256, 192, 128],
        k if AUDIO_FORMATS.contains(&k) => vec![320, 256, 192, 128],
        _ if resolutions.is_empty() => vec![0],
        _ => resolutions.iter().take(4).copied().collect(),
    }
}

pub fn format_args(kind: &str, quality: u32) -> Result<Vec<String>, &'static str> {
    let mut args = Vec::new();
    if AUDIO_FORMATS.contains(&kind) {
        let codec = if kind == "ogg" { "vorbis" } else { kind };
        args.extend(
            [
                "-f",
                "bestaudio/best",
                "--extract-audio",
                "--audio-format",
                codec,
            ]
            .map(String::from),
        );
        if !matches!(kind, "wav" | "flac") {
            args.extend(["--audio-quality".into(), format!("{quality}K")]);
        }
    } else if VIDEO_FORMATS.contains(&kind) {
        let cap = if quality == 0 {
            String::new()
        } else {
            format!("[height<={quality}]")
        };
        let selector = match kind {
            "webm" => format!("bv{cap}[ext=webm]+ba[ext=webm]/b{cap}[ext=webm]/bv{cap}+ba/b{cap}"),
            "mkv" => format!("bv{cap}+ba/b{cap}"),
            _ => format!("bv{cap}[ext=mp4]+ba[ext=m4a]/b{cap}[ext=mp4]/bv{cap}+ba/b{cap}"),
        };
        let merge = match kind {
            "webm" => "webm/mkv",
            "mp4" => "mp4",
            _ => "mkv",
        };
        args.extend([
            "-f".into(),
            selector,
            "--merge-output-format".into(),
            merge.into(),
        ]);
        args.extend([
            if matches!(kind, "mp4" | "mkv") {
                "--remux-video"
            } else {
                "--recode-video"
            }
            .into(),
            kind.into(),
        ]);
    } else {
        return Err("Unsupported output format");
    }
    Ok(args)
}

pub fn validate_url(raw: &str) -> Result<Url, &'static str> {
    let url = Url::parse(raw).map_err(|_| "Invalid URL")?;
    if !matches!(url.scheme(), "http" | "https") || url.host_str().is_none() {
        return Err("Only HTTP and HTTPS URLs are supported");
    }
    Ok(url)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn format_parity() {
        assert_eq!(quality_choices("opus", &[]), vec![256, 192, 128]);
        assert_eq!(quality_choices("flac", &[]), vec![0]);
        assert_eq!(
            quality_choices("mp4", &[2160, 1080, 720, 480, 360]),
            vec![2160, 1080, 720, 480]
        );
        assert!(
            format_args("mp4", 720)
                .unwrap()
                .iter()
                .any(|s| s.contains("[height<=720]"))
        );
        assert!(
            format_args("ogg", 192)
                .unwrap()
                .contains(&"vorbis".to_owned())
        );
        assert!(
            !format_args("wav", 0)
                .unwrap()
                .contains(&"--audio-quality".to_owned())
        );
        assert!(format_args("exe", 0).is_err());
    }

    #[test]
    fn url_validation() {
        assert!(validate_url("https://example.com/video").is_ok());
        assert!(validate_url("file:///tmp/video").is_err());
        assert!(validate_url("--help").is_err());
    }
}

pub mod links;
pub mod media;
pub mod storage;

pub mod tool_updates;
