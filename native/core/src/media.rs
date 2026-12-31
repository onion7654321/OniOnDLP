use crate::{
    AUDIO_FORMATS, format_args,
    links::classify,
    storage::{self, Result},
};
use serde::Deserialize;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::{
    collections::{BTreeMap, BTreeSet, VecDeque},
    env, fs,
    io::{self, BufRead, BufReader},
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    sync::mpsc::{self, Receiver, RecvTimeoutError},
    thread,
    time::{Duration, Instant, SystemTime},
};

const PROGRESS: &str = "__ONIONDLP_PROGRESS__";
const FILE: &str = "__ONIONDLP_FILE__";

#[derive(Deserialize)]
pub struct Job {
    pub id: String,
    pub url: String,
    pub title: String,
    pub kind: String,
    pub quality: u32,
    pub folder: String,
    pub mode: String,
    pub start: Option<u64>,
    pub end: Option<u64>,
    #[serde(default)]
    pub filename: String,
    #[serde(default)]
    pub replace: bool,
}

fn executable(name: &str) -> String {
    format!("{name}{}", env::consts::EXE_SUFFIX)
}

fn is_executable(path: &Path) -> bool {
    let Ok(metadata) = path.metadata() else {
        return false;
    };
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        if metadata.permissions().mode() & 0o111 == 0 {
            return false;
        }
    }
    metadata.is_file()
}

fn find_in_root(root: &Path, name: &str) -> Option<PathBuf> {
    let executable = executable(name);
    if root
        .file_name()
        .is_some_and(|file| file.eq_ignore_ascii_case(&executable))
        && is_executable(root)
    {
        return fs::canonicalize(root).ok();
    }
    for suffix in [
        "",
        "tools",
        "bin",
        "ffmpeg",
        "ffmpeg/bin",
        "tools/ffmpeg",
        "tools/ffmpeg/bin",
        "deno",
        "tools/deno",
    ] {
        let candidate = root.join(suffix).join(&executable);
        if is_executable(&candidate) {
            return fs::canonicalize(candidate).ok();
        }
    }
    None
}

fn homebrew_ffmpeg(name: &str, prefixes: &[&str]) -> Option<PathBuf> {
    // Both tools should come from the same installation. Prefer the full build.
    for formula in ["ffmpeg-full", "ffmpeg"] {
        for prefix in prefixes {
            let bin = Path::new(prefix).join("opt").join(formula).join("bin");
            if is_executable(&bin.join(executable("ffmpeg")))
                && is_executable(&bin.join(executable("ffprobe")))
            {
                return fs::canonicalize(bin.join(executable(name))).ok();
            }
        }
    }
    None
}

pub fn resolve_tool(name: &str, settings: &Value) -> Option<PathBuf> {
    if cfg!(target_os = "macos") && matches!(name, "ffmpeg" | "ffprobe") {
        let override_dir = storage::text(settings, "ffmpeg_dir");
        if !override_dir.is_empty()
            && let Some(path) = find_in_root(&storage::expand_home(override_dir), name)
        {
            return Some(path);
        }
        // Finder usually does not inherit the Homebrew PATH.
        let prefixes = if env::consts::ARCH == "aarch64" {
            ["/opt/homebrew", "/usr/local"]
        } else {
            ["/usr/local", "/opt/homebrew"]
        };
        if let Some(path) = homebrew_ffmpeg(name, &prefixes) {
            return Some(path);
        }
    }

    if let Some(path) = crate::tool_updates::managed_tool(name, settings)
        && is_executable(&path)
    {
        return fs::canonicalize(path).ok();
    }
    let installed = storage::app_dir().join("tools");
    let bundle = env::current_exe()
        .ok()
        .and_then(|path| path.parent().map(Path::to_path_buf));
    let mut roots = Vec::new();
    if name == "yt-dlp" {
        roots.push(installed.clone());
    }
    let override_key = match name {
        "ffmpeg" | "ffprobe" => "ffmpeg_dir",
        "deno" => "deno_dir",
        _ => "",
    };
    for key in [override_key, "tools_dir"] {
        let value = storage::text(settings, key);
        if !value.is_empty() {
            roots.push(storage::expand_home(value));
        }
    }
    if name != "yt-dlp" {
        roots.push(installed);
    }
    roots.extend(bundle);
    roots.push(storage::data_root().join("ClipForge").join("tools"));
    for root in roots {
        if let Some(path) = find_in_root(&root, name) {
            return Some(path);
        }
    }
    let executable = executable(name);
    let path = env::var_os("PATH").unwrap_or_default();
    let mut system: Vec<_> = env::split_paths(&path).collect();
    if cfg!(target_os = "macos") {
        system.extend(["/opt/homebrew/bin", "/usr/local/bin"].map(PathBuf::from));
    }
    system
        .into_iter()
        .filter(|root| root.is_absolute())
        .map(|root| root.join(&executable))
        .find(|candidate| is_executable(candidate))
        .and_then(|candidate| fs::canonicalize(candidate).ok())
}

pub fn tool_status(settings: &Value) -> Value {
    let tools = ["yt-dlp", "ffmpeg", "ffprobe", "deno"]
        .into_iter()
        .map(|name| (name.to_owned(), json!(resolve_tool(name, settings))))
        .collect();
    Value::Object(tools)
}

fn command(settings: &Value) -> Result<Command> {
    let tool = resolve_tool("yt-dlp", settings)
        .ok_or("yt-dlp not found. Set the tools folder in Settings.")?;
    let mut command = Command::new(tool);
    command
        .args([
            "--ignore-config",
            "--encoding",
            "utf-8",
            "--no-color",
            "--socket-timeout",
            "15",
            "--extractor-retries",
            "1",
        ])
        .env("PYTHONIOENCODING", "utf-8")
        .stdin(Stdio::null());
    if env::var_os("SSL_CERT_FILE").is_some_and(|path| Path::new(&path).is_file()) {
        command.args(["--compat-options", "no-certifi"]);
    }
    if let Some(deno) = resolve_tool("deno", settings) {
        command
            .arg("--js-runtimes")
            .arg(format!("deno:{}", deno.display()));
    }
    let file = storage::expand_home(storage::text(settings, "cookies_file"));
    if file.is_file() {
        command.arg("--cookies").arg(file);
    } else if settings["use_browser_cookies"] == true {
        let browser = storage::text(settings, "cookies_browser");
        if ["chrome", "edge", "firefox", "brave"].contains(&browser) {
            command.args(["--cookies-from-browser", browser]);
        }
    }
    configure_child(&mut command);
    Ok(command)
}

fn configure_child(command: &mut Command) {
    #[cfg(unix)]
    {
        use std::os::unix::process::CommandExt;
        command.process_group(0);
    }
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(0x08000000);
    }
}

fn tool_version(name: &str, path: &Path) -> Option<String> {
    let mut command = Command::new(path);
    command
        .arg(if matches!(name, "ffmpeg" | "ffprobe") {
            "-version"
        } else {
            "--version"
        })
        .stdin(Stdio::null());
    configure_child(&mut command);
    let (_sender, controls) = mpsc::channel();
    let mut first_line = None;
    let finished = run(
        command,
        &controls,
        Some(Duration::from_secs(4)),
        None,
        |stdout, line| {
            if stdout && first_line.is_none() && !line.trim().is_empty() {
                first_line = Some(line.trim().chars().take(256).collect());
            }
            None
        },
    )
    .ok()?;
    if finished.0 { first_line } else { None }
}

pub fn tool_versions(settings: &Value) -> Value {
    thread::scope(|scope| {
        let tasks = ["yt-dlp", "ffmpeg", "ffprobe", "deno"].map(|name| {
            (
                name,
                scope.spawn(move || {
                    let path = resolve_tool(name, settings);
                    let version = path.as_deref().and_then(|path| tool_version(name, path));
                    json!({"path": path, "version": version})
                }),
            )
        });
        Value::Object(
            tasks
                .into_iter()
                .map(|(name, task)| (name.to_owned(), task.join().unwrap_or(Value::Null)))
                .collect(),
        )
    })
}

fn terminate(child: &mut Child) {
    #[cfg(unix)]
    {
        let group = -(child.id() as i32);
        unsafe { libc::kill(group, libc::SIGTERM) };
        let deadline = Instant::now() + Duration::from_secs(2);
        while Instant::now() < deadline {
            if child.try_wait().ok().flatten().is_some() && unsafe { libc::kill(group, 0) } != 0 {
                return;
            }
            thread::sleep(Duration::from_millis(25));
        }
        unsafe { libc::kill(group, libc::SIGKILL) };
    }
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        let _ = Command::new("taskkill.exe")
            .args(["/PID", &child.id().to_string(), "/T", "/F"])
            .creation_flags(0x08000000)
            .output();
    }
    let _ = child.kill();
    let _ = child.wait();
}

fn run(
    mut command: Command,
    controls: &Receiver<String>,
    timeout: Option<Duration>,
    mut startup_timeout: Option<Duration>,
    mut consume: impl FnMut(bool, String) -> Option<&'static str>,
) -> Result<(bool, Option<&'static str>)> {
    let mut child = command
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    let stdout = child.stdout.take().expect("piped stdout");
    let stderr = child.stderr.take().expect("piped stderr");
    let (sender, receiver) = mpsc::sync_channel(64);
    for (stdout, pipe) in [
        (true, Box::new(stdout) as Box<dyn io::Read + Send>),
        (false, Box::new(stderr)),
    ] {
        let sender = sender.clone();
        thread::spawn(move || {
            let mut reader = BufReader::new(pipe);
            let mut line = Vec::new();
            loop {
                line.clear();
                match reader.read_until(b'\n', &mut line) {
                    Ok(size) if size != 0 => {
                        let line = String::from_utf8_lossy(&line)
                            .trim_end_matches(['\n', '\r'])
                            .to_owned();
                        if sender.send((stdout, line)).is_err() {
                            break;
                        }
                    }
                    _ => break,
                }
            }
        });
    }
    drop(sender);
    let start = Instant::now();
    let outcome = loop {
        let control = match controls.try_recv() {
            Ok(line) if line == "stop" => Some("Stopped"),
            Ok(line) if line == "cancel" => Some("Cancelled"),
            Err(mpsc::TryRecvError::Disconnected) => Some("Cancelled"),
            _ => None,
        };
        if let Some(status) = control {
            break Ok((false, Some(status)));
        }
        if timeout.is_some_and(|value| start.elapsed() >= value) {
            break Ok((false, Some("Limited")));
        }
        if startup_timeout.is_some_and(|limit| start.elapsed() >= limit) {
            break Ok((false, Some("Timed out")));
        }
        match receiver.recv_timeout(Duration::from_millis(75)) {
            Ok((stdout, line)) => {
                if line.starts_with(PROGRESS) || line.starts_with(FILE) {
                    startup_timeout = None;
                }
                if let Some(status) = consume(stdout, line) {
                    break Ok((false, Some(status)));
                }
            }
            Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => match child.try_wait() {
                Ok(Some(exit)) => break Ok((exit.success(), None)),
                Ok(None) => thread::sleep(Duration::from_millis(25)),
                Err(error) => break Err(error.into()),
            },
        }
    };
    if !matches!(outcome, Ok((_, None))) {
        terminate(&mut child);
    }
    outcome
}

fn audio_encoder(kind: &str) -> Option<&'static str> {
    match kind {
        "mp3" => Some("libmp3lame"),
        "m4a" | "aac" => Some("aac"),
        "opus" => Some("libopus"),
        "ogg" => Some("libvorbis"),
        "wav" => Some("pcm_s16le"),
        "flac" => Some("flac"),
        _ => None,
    }
}

fn encoder_name(line: &str) -> Option<&str> {
    let mut fields = line.split_whitespace();
    let flags = fields.next()?;
    if flags.len() != 6 || !flags.starts_with('A') {
        return None;
    }
    fields.next()
}

#[cfg(test)]
fn encoder_line(line: &str, expected: &str) -> bool {
    encoder_name(line) == Some(expected)
}

fn ffmpeg_fingerprint(ffmpeg: &Path) -> Option<String> {
    let path = ffmpeg.canonicalize().ok()?;
    let meta = fs::metadata(&path).ok()?;
    let modified = meta
        .modified()
        .ok()?
        .duration_since(SystemTime::UNIX_EPOCH)
        .ok()?
        .as_nanos();
    Some(format!("{}:{}:{}", path.display(), meta.len(), modified))
}

// The worker exits after each request; persist a small cache across downloads.
fn load_encoder_cache(path: &Path) -> BTreeMap<String, BTreeSet<String>> {
    fs::metadata(path)
        .ok()
        .filter(|meta| meta.len() <= 128 * 1024)
        .and_then(|_| fs::read(path).ok())
        .and_then(|bytes| serde_json::from_slice(&bytes).ok())
        .unwrap_or_default()
}

fn save_encoder_cache(path: &Path, cache: &BTreeMap<String, BTreeSet<String>>) {
    let Some(parent) = path.parent() else {
        return;
    };
    let temporary = storage::unique_temp_path(parent, "ffmpeg-encoders");
    let result = (|| -> Result<()> {
        use std::io::Write;

        fs::create_dir_all(parent)?;
        let mut file = fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&temporary)?;
        serde_json::to_writer(&mut file, cache)?;
        file.flush()?;
        drop(file);
        fs::rename(&temporary, path)?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(temporary);
    }
}

fn check_audio_encoder_with_cache(ffmpeg: &Path, kind: &str, cache_path: &Path) -> Result<()> {
    let Some(encoder) = audio_encoder(kind) else {
        return Ok(());
    };
    let fingerprint = ffmpeg_fingerprint(ffmpeg);
    let mut cache = load_encoder_cache(cache_path);
    let encoders = if let Some(ref key) = fingerprint
        && let Some(cached) = cache.get(key)
    {
        cached.clone()
    } else {
        let mut cmd = Command::new(ffmpeg);
        cmd.args(["-hide_banner", "-encoders"]).stdin(Stdio::null());
        configure_child(&mut cmd);
        let (_sender, controls) = mpsc::channel();
        let mut found = BTreeSet::new();
        let checked = run(
            cmd,
            &controls,
            Some(Duration::from_secs(5)),
            None,
            |_, line| {
                if let Some(name) = encoder_name(&line) {
                    found.insert(name.to_owned());
                }
                None
            },
        );
        if !matches!(checked, Ok((true, None))) {
            return Err(format!(
                "Could not check FFmpeg encoders at {}. Install a full FFmpeg build or select a working FFmpeg folder in Settings.",
                ffmpeg.display()
            )
            .into());
        }
        if let Some(key) = fingerprint
            && ffmpeg_fingerprint(ffmpeg).as_ref() == Some(&key)
        {
            // A different binary invalidates the previous cached encoder list.
            cache.clear();
            cache.insert(key, found.clone());
            save_encoder_cache(cache_path, &cache);
        }
        found
    };
    if !encoders.contains(encoder) {
        let hint = if cfg!(target_os = "macos") {
            "Run brew install ffmpeg-full, then restart OniOnDLP or select its bin folder in Settings."
        } else {
            "Install a full FFmpeg build or select a different FFmpeg folder in Settings."
        };
        return Err(format!(
            "FFmpeg at {} is missing the {} encoder ({}). {}",
            ffmpeg.display(),
            kind.to_uppercase(),
            encoder,
            hint
        )
        .into());
    }
    Ok(())
}

fn check_audio_encoder(ffmpeg: &Path, kind: &str) -> Result<()> {
    let cache_path = storage::app_dir().join("ffmpeg-encoders.json");
    check_audio_encoder_with_cache(ffmpeg, kind, &cache_path)
}

fn source_url(raw: &str) -> Result<crate::links::Link> {
    let link = classify(raw)?;
    if !link.enabled {
        return Err(format!("{} downloads are disabled in this release.", link.source).into());
    }
    Ok(link)
}

pub fn probe(raw: &str, settings: &Value, controls: &Receiver<String>) -> Result<Value> {
    let link = source_url(raw)?;
    let mut cmd = command(settings)?;
    let playlist = link.mode == "playlist";
    cmd.args(["--no-warnings", "--dump-single-json"]);
    if playlist {
        cmd.args(["--yes-playlist", "--flat-playlist", "--playlist-items", "1"]);
    } else {
        cmd.arg("--no-playlist");
    }
    cmd.arg("--").arg(link.url.as_str());
    let mut output = String::new();
    let mut log = VecDeque::new();
    let (ok, reason) = run(
        cmd,
        controls,
        Some(Duration::from_secs(90)),
        None,
        |stdout, line| {
            if stdout {
                if output.len().saturating_add(line.len()) > 16 * 1024 * 1024 {
                    return Some("Metadata too large");
                }
                output.push_str(&line);
                output.push('\n');
            } else {
                add_log(&mut log, line);
            }
            None
        },
    )?;
    if let Some(reason) = reason {
        return Err(if reason == "Limited" {
            "Metadata request timed out."
        } else {
            reason
        }
        .into());
    }
    if !ok {
        return Err(readable_error(&log, "Could not read media metadata.").into());
    }
    let info: Value = serde_json::from_str(&output)?;
    let is_playlist = info["entries"].is_array();
    if is_playlist && info["entries"].as_array().is_some_and(Vec::is_empty) {
        return Err("This playlist has no accessible items.".into());
    }
    let is_live = info["is_live"] == true
        || matches!(
            info["live_status"].as_str(),
            Some("is_live" | "is_upcoming")
        );
    let mut resolutions = Vec::new();
    if let Some(formats) = info["formats"].as_array() {
        for format in formats {
            if format["vcodec"] != "none"
                && let Some(height) = format["height"].as_u64()
                && height > 0
            {
                resolutions.push(height);
            }
        }
    }
    if resolutions.is_empty()
        && let Some(height) = info["height"].as_u64()
        && height > 0
    {
        resolutions.push(height);
    }
    resolutions.sort_unstable_by(|a, b| b.cmp(a));
    resolutions.dedup();
    resolutions.truncate(4);
    Ok(json!({
        "title": info["title"].as_str().unwrap_or(if is_playlist { "Playlist" } else { "Untitled video" }),
        "channel": info["channel"].as_str().or_else(|| info["uploader"].as_str()).unwrap_or_default(),
        "thumbnail": info["thumbnail"].as_str().filter(|url| crate::validate_url(url).is_ok()),
        "duration": info["duration"], "resolutions": resolutions, "preview": preview_source(&info),
        "mode": if is_playlist { "playlist" } else if is_live { "stream" } else { "video" },
    }))
}

fn preview_url(format: &Value) -> Option<&str> {
    if !matches!(
        format["protocol"].as_str(),
        None | Some("http" | "https" | "m3u8" | "m3u8_native")
    ) {
        return None;
    }
    let raw = format["url"].as_str()?;
    let url = crate::validate_url(raw).ok()?;
    (url.username().is_empty() && url.password().is_none()).then_some(raw)
}

fn codec_present(format: &Value, codec: &str) -> bool {
    format[codec].as_str().is_some_and(|codec| codec != "none")
}

fn preview_headers(entries: &[&Value]) -> serde_json::Map<String, Value> {
    let mut headers = serde_json::Map::new();
    for entry in entries {
        if let Some(values) = entry.as_object() {
            for (name, value) in values {
                let name = name.to_ascii_lowercase();
                if matches!(
                    name.as_str(),
                    "user-agent" | "referer" | "origin" | "accept" | "accept-language"
                ) && let Some(value) = value.as_str()
                    && !value.chars().any(char::is_control)
                {
                    headers.insert(name, json!(value));
                }
            }
        }
    }
    headers
}

fn preview_variant(info: &Value, video: &Value, audio: Option<&Value>) -> Option<Value> {
    let common = [&info["http_headers"], &video["http_headers"]];
    Some(json!({
        "url": preview_url(video)?,
        "audio_url": audio.and_then(preview_url),
        "height": video["height"].as_u64().filter(|height| *height > 0),
        "headers": preview_headers(&common),
        "audio_headers": audio.map(|audio| preview_headers(&[
            common[0], common[1], &audio["http_headers"]
        ])),
    }))
}

fn preview_source(info: &Value) -> Option<Value> {
    let formats: Vec<_> = info["formats"]
        .as_array()?
        .iter()
        .filter(|format| preview_url(format).is_some())
        .collect();
    let video_rank = |format: &&Value| {
        let height = format["height"].as_u64().unwrap_or_default();
        (
            (1..=720).contains(&height),
            height.min(720),
            format["ext"] == "mp4",
        )
    };
    let audio = formats
        .iter()
        .copied()
        .filter(|format| !codec_present(format, "vcodec") && codec_present(format, "acodec"))
        .max_by_key(|format| format["abr"].as_f64().unwrap_or_default() as u64);
    let combined = formats
        .iter()
        .copied()
        .filter(|format| codec_present(format, "vcodec") && codec_present(format, "acodec"))
        .max_by_key(video_rank);
    let video = formats
        .iter()
        .copied()
        .filter(|format| codec_present(format, "vcodec") && !codec_present(format, "acodec"))
        .max_by_key(video_rank);
    let (media, extra_audio) = match (combined, video, audio) {
        (Some(combined), _, _) => (combined, None),
        (None, Some(video), audio) => (video, audio),
        (None, None, Some(audio)) => (audio, None),
        (None, None, None) => return None,
    };

    let mut source = preview_variant(info, media, extra_audio)?;
    let rank = |format: &Value| {
        (
            codec_present(format, "acodec"),
            format["ext"] == "mp4",
            format["tbr"].as_f64().unwrap_or_default() as u64,
        )
    };
    let mut heights: BTreeMap<u64, &Value> = BTreeMap::new();
    for format in formats {
        if !codec_present(format, "vcodec")
            || (audio.is_none()
                && codec_present(media, "acodec")
                && !codec_present(format, "acodec"))
        {
            continue;
        }
        let Some(height) = format["height"].as_u64().filter(|height| *height > 0) else {
            continue;
        };
        if source["height"] == height {
            continue;
        }
        let preferred = heights.entry(height).or_insert(format);
        if rank(format) > rank(preferred) {
            *preferred = format;
        }
    }
    source["qualities"] = json!(
        heights
            .into_values()
            .rev()
            .filter_map(|format| {
                let extra_audio = if codec_present(format, "acodec") {
                    None
                } else {
                    audio
                };
                preview_variant(info, format, extra_audio)
            })
            .collect::<Vec<_>>()
    );
    Some(source)
}

fn add_log(log: &mut VecDeque<String>, line: String) {
    if !line.is_empty() {
        if log.len() >= 220 {
            log.pop_front();
        }
        log.push_back(line.chars().take(1000).collect());
    }
}

fn readable_error(log: &VecDeque<String>, fallback: &str) -> String {
    log.iter()
        .rev()
        .find_map(|line| line.strip_prefix("ERROR: "))
        .unwrap_or(fallback)
        .chars()
        .take(450)
        .collect()
}

pub fn safe_name(name: &str) -> Result<String> {
    const MAX_NAME_BYTES: usize = 150;
    let mut value = String::new();
    for ch in name.trim().chars() {
        let ch = if ch.is_control() || "<>:\"/\\|?*".contains(ch) {
            '_'
        } else {
            ch
        };
        if value.len() + ch.len_utf8() > MAX_NAME_BYTES {
            break;
        }
        value.push(ch);
    }
    let value = value.trim_end_matches([' ', '.']);
    if value.is_empty() {
        return Err("Enter a valid filename.".into());
    }
    let first = value
        .split('.')
        .next()
        .unwrap_or_default()
        .to_ascii_uppercase();
    let reserved = matches!(first.as_str(), "CON" | "PRN" | "AUX" | "NUL")
        || ["COM", "LPT"].iter().any(|prefix| {
            first.strip_prefix(prefix).is_some_and(|suffix| {
                matches!(suffix, "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9")
            })
        });
    Ok(if reserved {
        let mut end = value.len().min(MAX_NAME_BYTES - 1);
        while !value.is_char_boundary(end) {
            end -= 1;
        }
        format!("_{}", value[..end].trim_end_matches([' ', '.']))
    } else {
        value.to_owned()
    })
}

fn partial_dir(folder: &Path, id: &str) -> PathBuf {
    let digest = format!("{:x}", Sha256::digest(id.as_bytes()));
    folder.join(".vocaflop-partials").join(&digest[..24])
}

pub fn discard(folder: &Path, id: &str) -> Result<()> {
    let path = partial_dir(folder, id);
    if path.is_dir() {
        fs::remove_dir_all(&path)?;
        let _ = fs::remove_dir(path.parent().expect("parent of partial job folder"));
    }
    Ok(())
}

fn timestamp(seconds: u64) -> String {
    format!(
        "{:02}:{:02}:{:02}",
        seconds / 3600,
        seconds / 60 % 60,
        seconds % 60
    )
}

fn result(status: &str, message: &str, files: &[PathBuf], log: &VecDeque<String>) -> Value {
    let log = log
        .iter()
        .map(String::as_str)
        .collect::<Vec<_>>()
        .join("\n");
    json!({"status": status, "error": message, "files": files, "log": log})
}

fn replace_output(target: &Path, files: &mut [PathBuf], log: &VecDeque<String>) -> Value {
    if files.len() != 1 {
        return result(
            "Failed",
            "Expected one replacement output file. Downloaded files were kept in the staging folder.",
            files,
            log,
        );
    }
    match fs::rename(&files[0], target) {
        Ok(()) => {
            files[0] = target.to_path_buf();
            result("Completed", "", files, log)
        }
        Err(error) => result(
            "Failed",
            &format!(
                "Could not replace existing file ({error}). Downloaded file was kept at {}.",
                files[0].display()
            ),
            files,
            log,
        ),
    }
}

pub fn download(
    job: &mut Job,
    settings: &Value,
    controls: &Receiver<String>,
    emit: &mut impl FnMut(Value),
) -> Result<Value> {
    let link = source_url(&job.url)?;
    if !matches!(job.mode.as_str(), "video" | "playlist" | "stream")
        || (job.mode != "video" && (job.start.is_some() || job.end.is_some()))
        || job
            .end
            .is_some_and(|end| end <= job.start.unwrap_or_default())
    {
        return Err("Invalid download type or cut range.".into());
    }
    if link.source == "SoundCloud" && !AUDIO_FORMATS.contains(&job.kind.as_str()) {
        return Err("SoundCloud is audio-only. Choose an audio format.".into());
    }
    let format = format_args(&job.kind, job.quality)?;
    let ffmpeg = resolve_tool("ffmpeg", settings).ok_or(if cfg!(target_os = "macos") {
        "FFmpeg not found. Run brew install ffmpeg-full or select the FFmpeg folder in Settings."
    } else {
        "FFmpeg not found. Set the tools folder in Settings."
    })?;
    let ffdir = ffmpeg.parent().ok_or("Invalid FFmpeg path.")?;
    if !is_executable(&ffdir.join(executable("ffprobe"))) {
        return Err("Place FFprobe next to FFmpeg in the tools folder.".into());
    }
    check_audio_encoder(&ffmpeg, &job.kind)?;
    if job.folder.trim().is_empty() {
        return Err("Choose a download folder.".into());
    }
    let mut cmd = command(settings)?;
    let chosen = storage::expand_home(&job.folder);
    fs::create_dir_all(&chosen)?;
    let chosen = chosen.canonicalize()?;
    let mut folder = chosen.clone();
    if job.mode == "playlist" {
        folder.push(safe_name(&job.title).unwrap_or_else(|_| "Playlist".to_owned()));
        fs::create_dir_all(&folder)?;
        folder = folder.canonicalize()?;
        if folder.parent() != Some(&chosen) {
            return Err("Playlist folder is outside the selected download folder.".into());
        }
    }
    let extension = format!(".{}", job.kind);
    let custom = if job.filename.trim().is_empty() || job.mode == "playlist" {
        None
    } else {
        let name = safe_name(&job.filename)?;
        let base = if name.to_ascii_lowercase().ends_with(&extension) {
            safe_name(&name[..name.len() - extension.len()])?
        } else {
            name
        };
        Some(base)
    };
    let named_target = custom
        .as_ref()
        .map(|name| folder.join(format!("{name}{extension}")));
    if !job.replace && named_target.as_ref().is_some_and(|path| path.exists()) {
        return Ok(result(
            "Exists",
            "A file with that name already exists.",
            &[],
            &VecDeque::new(),
        ));
    }
    let partial = partial_dir(&folder, &job.id);
    fs::create_dir_all(&partial)?;
    let output = if job.replace && named_target.is_some() {
        partial.join("replacement")
    } else {
        folder.clone()
    };
    fs::create_dir_all(&output)?;
    let template = if let Some(name) = &custom {
        format!("{}.%(ext)s", name.replace('%', "%%"))
    } else if job.mode == "playlist" {
        "%(playlist_index)s - %(title).180B [%(id)s].%(ext)s".to_owned()
    } else {
        "%(title).180B [%(id)s].%(ext)s".to_owned()
    };
    cmd.args([
        "--newline",
        "--windows-filenames",
        "--continue",
        "--no-overwrites",
        "--no-mtime",
        "--no-simulate",
        "--progress",
        "--retries",
        "5",
        "--fragment-retries",
        "5",
        "--concurrent-fragments",
        "1",
        "--progress-delta",
        "0.5",
        "--ffmpeg-location",
    ])
    .arg(ffdir)
    .arg("-P")
    .arg(&output)
    .arg("-P")
    .arg(format!("temp:{}", partial.display()))
    .arg("-o")
    .arg(template)
    .arg("--progress-template")
    .arg(format!(
        "download:{PROGRESS}%(progress._percent_str)s|%(progress.downloaded_bytes)s"
    ))
    .arg("--print")
    .arg(format!("after_move:{FILE}%(filepath)j"))
    .args(format);
    if link.source == "Niconico" && job.mode != "stream" && job.start.is_none() && job.end.is_none()
    {
        cmd.args([
            "--downloader",
            "m3u8:native",
            "--abort-on-unavailable-fragments",
        ]);
    }
    if job.mode == "playlist" {
        cmd.args(["--yes-playlist", "--no-abort-on-error"]);
        let max_items = storage::count(settings, "playlist_max_videos");
        if max_items > 0 {
            cmd.arg("--playlist-end").arg(max_items.to_string());
        }
    } else {
        cmd.arg("--no-playlist");
    }
    let max_mb = storage::count(settings, "max_size_mb");
    let max_bytes = max_mb.saturating_mul(1024 * 1024);
    if max_mb > 0 {
        cmd.arg("--max-filesize").arg(format!("{max_mb}M"));
    }
    if job.start.is_some() || job.end.is_some() {
        let start = timestamp(job.start.unwrap_or_default());
        let end = job.end.map(timestamp).unwrap_or_else(|| "inf".to_owned());
        cmd.arg("--download-sections")
            .arg(format!("*{start}-{end}"))
            .arg("--force-keyframes-at-cuts");
    }
    cmd.arg("--").arg(link.url.as_str());
    job.folder = folder.to_string_lossy().into_owned();
    storage::start_history(job)?;
    emit(json!({"event": "folder", "folder": job.folder}));
    let mut files = Vec::new();
    let mut log = VecDeque::new();
    let timeout = (job.mode == "stream").then(|| {
        Duration::from_secs(
            storage::count(settings, "stream_limit_minutes")
                .max(1)
                .saturating_mul(60),
        )
    });
    let outcome = run(
        cmd,
        controls,
        timeout,
        (job.start.is_none() && job.end.is_none()).then_some(Duration::from_secs(150)),
        |_, line| {
            if let Some(progress) = line.strip_prefix(PROGRESS) {
                if let Some((percent, size)) = progress.split_once('|') {
                    if max_bytes != 0
                        && size
                            .trim()
                            .parse::<u64>()
                            .is_ok_and(|size| size > max_bytes)
                    {
                        return Some("Too large");
                    }
                    if let Ok(percent) = percent.trim().trim_end_matches('%').parse::<f64>()
                        && percent.is_finite()
                    {
                        emit(
                            json!({"event":"progress", "progress":(percent / 100.0).clamp(0.0, 0.99)}),
                        );
                    }
                }
            } else if let Some(file) = line.strip_prefix(FILE) {
                if let Ok(path) = serde_json::from_str::<PathBuf>(file.trim())
                    && !files.contains(&path)
                {
                    files.push(path);
                }
                emit(json!({"event":"progress", "progress":0.99, "status":"Processing..."}));
            } else {
                add_log(&mut log, line);
            }
            None
        },
    );
    let valid_file = |path: &Path| {
        path.metadata().is_ok_and(|m| m.is_file() && m.len() > 0)
            && path
                .canonicalize()
                .is_ok_and(|path| path.parent() == Some(output.as_path()))
            && path
                .extension()
                .is_some_and(|value| value.eq_ignore_ascii_case(&job.kind))
    };
    files.retain(|path| valid_file(path));
    let completed = match outcome {
        Err(error) => result("Failed", &error.to_string(), &files, &log),
        Ok((_, Some("Too large"))) => {
            result("Failed", "Maximum download size exceeded.", &files, &log)
        }
        Ok((_, Some("Limited"))) => result("Limited", "Stream time limit reached.", &files, &log),
        Ok((_, Some("Timed out"))) => result(
            "Failed",
            "The download did not start in time. Retry the download.",
            &files,
            &log,
        ),
        Ok((_, Some(status))) => result(status, "", &files, &log),
        Ok((false, _)) => result(
            "Failed",
            &readable_error(&log, "Download failed."),
            &files,
            &log,
        ),
        Ok((true, _)) if files.is_empty() => result(
            "Failed",
            &readable_error(&log, "No valid output file was created."),
            &files,
            &log,
        ),
        Ok((true, _))
            if max_bytes != 0
                && files
                    .iter()
                    .any(|path| path.metadata().is_ok_and(|m| m.len() > max_bytes)) =>
        {
            result(
                "Limited",
                "Output exceeds size limit after merging.",
                &files,
                &log,
            )
        }
        Ok((true, _)) if log.iter().any(|line| line.starts_with("ERROR: ")) => {
            result("Partial", "Some playlist items failed.", &files, &log)
        }
        Ok((true, _)) => {
            if let Some(target) = named_target.filter(|_| job.replace) {
                replace_output(&target, &mut files, &log)
            } else {
                result("Completed", "", &files, &log)
            }
        }
    };
    if matches!(
        completed["status"].as_str(),
        Some("Completed" | "Cancelled")
    ) && let Err(error) = discard(&folder, &job.id)
    {
        emit(json!({"event":"warning", "message": error.to_string()}));
    }
    if let Err(error) = storage::finish_history(&job.id, &completed) {
        emit(json!({"event":"warning", "message": error.to_string()}));
    }
    Ok(completed)
}

#[cfg(test)]
mod ffmpeg_tests {
    use super::*;

    #[test]
    fn audio_formats_use_the_encoders_requested_by_yt_dlp() {
        assert_eq!(audio_encoder("mp3"), Some("libmp3lame"));
        assert_eq!(audio_encoder("opus"), Some("libopus"));
        assert_eq!(audio_encoder("ogg"), Some("libvorbis"));
        assert_eq!(audio_encoder("m4a"), Some("aac"));
        assert_eq!(audio_encoder("aac"), Some("aac"));
        assert_eq!(audio_encoder("wav"), Some("pcm_s16le"));
        assert_eq!(audio_encoder("flac"), Some("flac"));
        assert_eq!(audio_encoder("mp4"), None);
        assert!(encoder_line(" A....D libmp3lame MP3", "libmp3lame"));
        assert!(encoder_line(" A..... libopus Opus", "libopus"));
        assert!(!encoder_line(" A..... opus Opus", "libopus"));
        assert!(!encoder_line(" V..... libopus Not audio", "libopus"));
        assert!(!encoder_line(" A..... libvorbis_extra", "libvorbis"));
        assert!(!encoder_line(" Unknown encoder libvorbis", "libvorbis"));
    }

    #[test]
    fn safe_name_truncates_by_utf8_bytes_not_characters() -> Result<()> {
        let cjk = safe_name(&"あ".repeat(120))?;
        assert!(cjk.len() <= 150);
        assert_eq!(cjk.chars().count(), 50);

        let emoji = safe_name(&"🎵".repeat(80))?;
        assert!(emoji.len() <= 150);
        assert_eq!(emoji.chars().count(), 37);

        let mixed = safe_name("  bad:name?.mp4  ")?;
        assert_eq!(mixed, "bad_name_.mp4");

        let reserved = safe_name("CON.txt")?;
        assert_eq!(reserved, "_CON.txt");
        assert_eq!(safe_name("a\u{0085}b")?, "a_b");
        let long_reserved = safe_name(&format!("CON.{}", "あ".repeat(80)))?;
        assert!(long_reserved.len() <= 150);
        assert!(long_reserved.starts_with("_CON."));

        assert!(safe_name("...").is_err());
        Ok(())
    }

    #[test]
    fn encoder_cache_reuses_only_the_matching_binary() -> Result<()> {
        let root = storage::unique_temp_path(&env::temp_dir(), "oniondlp-enc-cache");
        fs::create_dir_all(&root)?;
        let result = (|| -> Result<()> {
            let fake_bin = root.join("ffmpeg");
            fs::write(&fake_bin, b"not-executed")?;
            let cache_path = root.join("ffmpeg-encoders.json");
            let key = ffmpeg_fingerprint(&fake_bin).ok_or("Missing fingerprint")?;
            let cache = BTreeMap::from([(key, BTreeSet::from(["libmp3lame".to_owned()]))]);
            save_encoder_cache(&cache_path, &cache);
            assert!(check_audio_encoder_with_cache(&fake_bin, "mp3", &cache_path).is_ok());
            assert!(check_audio_encoder_with_cache(&fake_bin, "opus", &cache_path).is_err());
            fs::write(&fake_bin, b"changed-binary")?;
            assert!(check_audio_encoder_with_cache(&fake_bin, "mp3", &cache_path).is_err());
            Ok(())
        })();
        let _ = fs::remove_dir_all(root);
        result
    }

    #[test]
    fn failed_replacement_keeps_staged_files_recoverable() -> Result<()> {
        let root = storage::unique_temp_path(&env::temp_dir(), "oniondlp-replace-test");
        fs::create_dir_all(&root)?;
        let result = (|| -> Result<()> {
            let target = root.join("target.mp3");
            fs::create_dir(&target)?;
            let staged = root.join("staged.mp3");
            fs::write(&staged, b"downloaded")?;
            let mut files = vec![staged.clone()];
            let outcome = replace_output(&target, &mut files, &VecDeque::new());
            assert_eq!(outcome["status"], "Failed");
            assert!(outcome["error"].as_str().unwrap().contains("staged.mp3"));
            assert!(staged.is_file());
            assert_eq!(files.as_slice(), std::slice::from_ref(&staged));
            files.push(root.join("extra.mp3"));
            let outcome = replace_output(&target, &mut files, &VecDeque::new());
            assert_eq!(outcome["status"], "Failed");
            assert_eq!(files.len(), 2);
            Ok(())
        })();
        let _ = fs::remove_dir_all(root);
        result
    }

    #[cfg(unix)]
    #[test]
    fn homebrew_prefers_full_and_requires_a_matching_probe() -> Result<()> {
        use std::os::unix::fs::PermissionsExt;

        let root = env::temp_dir().join(format!("oniondlp-brew-test-{}", std::process::id()));
        let result = (|| -> Result<()> {
            let full = root.join("opt/ffmpeg-full/bin");
            let regular = root.join("opt/ffmpeg/bin");
            for directory in [&full, &regular] {
                fs::create_dir_all(directory)?;
                for tool in ["ffmpeg", "ffprobe"] {
                    let path = directory.join(executable(tool));
                    fs::write(&path, b"test")?;
                    fs::set_permissions(&path, fs::Permissions::from_mode(0o700))?;
                }
            }
            let prefixes = [root.to_str().ok_or("Invalid test path")?];
            assert_eq!(
                homebrew_ffmpeg("ffmpeg", &prefixes),
                Some(full.join("ffmpeg").canonicalize()?)
            );
            fs::remove_file(full.join("ffprobe"))?;
            assert_eq!(
                homebrew_ffmpeg("ffmpeg", &prefixes),
                Some(regular.join("ffmpeg").canonicalize()?)
            );
            assert_eq!(
                homebrew_ffmpeg("ffprobe", &prefixes),
                Some(regular.join("ffprobe").canonicalize()?)
            );
            Ok(())
        })();
        let _ = fs::remove_dir_all(root);
        result
    }
}

#[cfg(test)]
mod preview_tests {
    use super::*;

    #[test]
    fn falls_back_to_separate_video_and_audio_without_forwarding_cookies() {
        let source = preview_source(&json!({
            "formats": [
                {"url":"https://example.org/video","vcodec":"avc1","acodec":"none","height":720},
                {"url":"https://example.org/audio","vcodec":"none","acodec":"opus",
                 "http_headers":{"Origin":"https://example.org","Cookie":"private"}},
                {"url":"file:///local","vcodec":"avc1","acodec":"aac","height":720}
            ],
            "http_headers": {"User-Agent":"test player","Cookie":"session=test"}
        }))
        .unwrap();
        assert_eq!(source["url"], "https://example.org/video");
        assert_eq!(source["audio_url"], "https://example.org/audio");
        assert_eq!(source["headers"], json!({"user-agent":"test player"}));
        assert_eq!(
            source["audio_headers"],
            json!({"user-agent":"test player","origin":"https://example.org"})
        );
    }

    #[test]
    fn offers_distinct_playable_heights_with_audio_and_headers() {
        let source = preview_source(&json!({
            "formats": [
                {"url":"https://example.org/360","vcodec":"avc1","acodec":"aac","height":360},
                {"url":"https://example.org/1080","vcodec":"avc1","acodec":"none","height":1080,
                 "http_headers":{"Referer":"https://example.org/watch","Cookie":"secret"}},
                {"url":"https://example.org/240-split","vcodec":"avc1","acodec":"none","height":240},
                {"url":"https://example.org/240","vcodec":"avc1","acodec":"aac","height":240},
                {"url":"https://example.org/audio","vcodec":"none","acodec":"opus"},
                {"url":"https://example.org/dash","protocol":"http_dash_segments",
                 "vcodec":"avc1","acodec":"aac","height":2160}
            ],
            "http_headers":{"User-Agent":"test player"}
        }))
        .unwrap();
        assert_eq!(source["url"], "https://example.org/360");
        let qualities = source["qualities"].as_array().unwrap();
        assert_eq!(qualities.len(), 2);
        assert_eq!(qualities[0]["height"], 1080);
        assert_eq!(qualities[0]["audio_url"], "https://example.org/audio");
        assert_eq!(
            qualities[0]["headers"],
            json!({"user-agent":"test player","referer":"https://example.org/watch"})
        );
        assert_eq!(qualities[1]["url"], "https://example.org/240");
        assert_eq!(qualities[1]["audio_url"], Value::Null);
    }
}
