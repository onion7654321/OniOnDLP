use crate::storage::{self, Result};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{
    collections::BTreeMap,
    fs::{self, File, OpenOptions},
    io::{self, BufReader, Write},
    path::{Path, PathBuf},
};

type ActiveTools = BTreeMap<String, ActiveTool>;

#[derive(Deserialize, Serialize)]
struct ActiveTool {
    id: String,
    version: [u32; 3],
    tools_dir: String,
    override_dir: String,
}

#[derive(Deserialize)]
struct PreparedTool {
    tool: String,
    version: [u32; 3],
    files: BTreeMap<String, String>,
}

pub fn root() -> PathBuf {
    storage::app_dir().join("tools").join("updates")
}

fn active(root: &Path) -> Result<ActiveTools> {
    match fs::read(root.join("active.json")) {
        Ok(data) => Ok(serde_json::from_slice(&data)?),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(BTreeMap::new()),
        Err(error) => Err(error.into()),
    }
}

fn group(name: &str) -> &str {
    if name == "ffprobe" { "ffmpeg" } else { name }
}

fn override_key(tool: &str) -> &str {
    match tool {
        "ffmpeg" => "ffmpeg_dir",
        "deno" => "deno_dir",
        _ => "",
    }
}

fn is_digest(value: &str) -> bool {
    value.len() == 64 && value.bytes().all(|byte| byte.is_ascii_hexdigit())
}

fn tools_for(id: &str) -> Option<(&str, &'static [&'static str])> {
    let (name, digest) = id.rsplit_once('-')?;
    if !is_digest(digest) {
        return None;
    }
    let names = match name {
        "yt-dlp" => &["yt-dlp"][..],
        "ffmpeg" => &["ffmpeg", "ffprobe"][..],
        "deno" => &["deno"][..],
        _ => return None,
    };
    Some((name, names))
}

fn filename(name: &str) -> String {
    format!("{name}{}", std::env::consts::EXE_SUFFIX)
}

pub fn managed_tool(name: &str, settings: &serde_json::Value) -> Option<PathBuf> {
    managed_tool_at(&root(), name, settings, cfg!(target_os = "macos"))
}

fn managed_tool_at(
    root: &Path,
    name: &str,
    settings: &serde_json::Value,
    macos: bool,
) -> Option<PathBuf> {
    let group = group(name);
    if macos && group == "ffmpeg" {
        return None;
    }
    let state = active(root).ok()?;
    let installed = state.get(group)?;
    let (tool, _) = tools_for(&installed.id)?;
    if tool != group
        || installed.tools_dir != storage::text(settings, "tools_dir")
        || installed.override_dir != storage::text(settings, override_key(group))
    {
        return None;
    }
    Some(
        root.join("packages")
            .join(&installed.id)
            .join(filename(name)),
    )
}

fn write_active(root: &Path, state: &ActiveTools) -> Result<()> {
    let temporary = storage::unique_temp_path(root, "active");
    let result = (|| -> Result<()> {
        let mut output = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&temporary)?;
        serde_json::to_writer(&mut output, state)?;
        output.write_all(b"\n")?;
        output.sync_all()?;
        drop(output);
        fs::rename(&temporary, root.join("active.json"))?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    result
}

pub fn activate(ids: &[String], settings: &serde_json::Value) -> Result<Vec<String>> {
    if cfg!(target_os = "macos")
        && ids
            .iter()
            .any(|id| tools_for(id).is_some_and(|(tool, _)| tool == "ffmpeg"))
    {
        return Err(
            "Install ffmpeg-full through Homebrew instead of the old macOS package.".into(),
        );
    }
    activate_at(&root(), ids, settings)
}

fn activate_at(root: &Path, ids: &[String], settings: &serde_json::Value) -> Result<Vec<String>> {
    if ids.is_empty() || ids.len() > 3 {
        return Err("No valid tool updates selected.".into());
    }
    let packages = root.join("packages").canonicalize()?;
    let lock = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(root.join("apply.lock"))?;
    lock.lock()?;
    let mut state = active(root)?;
    let mut done = Vec::new();
    for id in ids {
        let (name, executables) = tools_for(id).ok_or("Invalid tool update identifier.")?;
        let directory = packages.join(id);
        if directory.canonicalize()? != directory {
            return Err("Invalid tool update directory.".into());
        }
        let info: PreparedTool =
            serde_json::from_slice(&fs::read(directory.join("verified.json"))?)?;
        if info.tool != name || info.files.len() != executables.len() {
            return Err("Tool update contents are incomplete.".into());
        }
        if state
            .get(name)
            .is_some_and(|item| item.version > info.version)
        {
            return Err("A newer tool version is already active.".into());
        }
        for executable in executables {
            let name = filename(executable);
            let expected = info
                .files
                .get(&name)
                .filter(|value| is_digest(value))
                .ok_or("Missing tool checksum.")?;
            let path = directory.join(name);
            let metadata = path.symlink_metadata()?;
            if !metadata.is_file() || metadata.len() == 0 {
                return Err("Missing tool executable.".into());
            }
            let mut bytes = BufReader::new(File::open(&path)?);
            let mut digest = Sha256::new();
            io::copy(&mut bytes, &mut digest)?;
            if !format!("{:x}", digest.finalize()).eq_ignore_ascii_case(expected) {
                return Err("A staged tool no longer matches its verified download.".into());
            }
            #[cfg(unix)]
            {
                use std::os::unix::fs::PermissionsExt;
                fs::set_permissions(path, fs::Permissions::from_mode(0o700))?;
            }
        }
        state.insert(
            name.to_owned(),
            ActiveTool {
                id: id.clone(),
                version: info.version,
                tools_dir: storage::text(settings, "tools_dir").to_owned(),
                override_dir: storage::text(settings, override_key(name)).to_owned(),
            },
        );
        done.push(name.to_owned());
    }
    write_active(root, &state)?;
    Ok(done)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn managed_tool_skips_legacy_macos_ffmpeg() -> Result<()> {
        let root = storage::unique_temp_path(&std::env::temp_dir(), "oniondlp-legacy-ffmpeg");
        fs::create_dir_all(&root)?;
        let result = (|| -> Result<()> {
            let id = format!("ffmpeg-{}", "1".repeat(64));
            let state = BTreeMap::from([(
                "ffmpeg".to_owned(),
                ActiveTool {
                    id: id.clone(),
                    version: [9, 1, 0],
                    tools_dir: String::new(),
                    override_dir: String::new(),
                },
            )]);
            write_active(&root, &state)?;
            let settings = serde_json::json!({"tools_dir": "", "ffmpeg_dir": ""});
            for name in ["ffmpeg", "ffprobe"] {
                assert_eq!(managed_tool_at(&root, name, &settings, true), None);
                assert_eq!(
                    managed_tool_at(&root, name, &settings, false),
                    Some(root.join("packages").join(&id).join(filename(name)))
                );
            }
            Ok(())
        })();
        let _ = fs::remove_dir_all(root);
        result
    }

    #[test]
    fn activation_keeps_the_existing_tools_if_any_binary_is_corrupt() -> Result<()> {
        let root = std::env::temp_dir().join(format!("oniondlp-tools-test-{}", std::process::id()));
        let ffmpeg_id = format!("ffmpeg-{}", "1".repeat(64));
        let directory = root.join("packages").join(&ffmpeg_id);
        fs::create_dir_all(&directory)?;
        let result = (|| -> Result<()> {
            let bytes = b"placeholder";
            let digest = format!("{:x}", Sha256::digest(bytes));
            let mut files = BTreeMap::new();
            for name in ["ffmpeg", "ffprobe"].map(filename) {
                fs::write(directory.join(&name), bytes)?;
                files.insert(name, digest.clone());
            }
            fs::write(
                directory.join("verified.json"),
                serde_json::to_vec(&serde_json::json!({
                    "tool": "ffmpeg", "version": [9, 1, 0], "files": files
                }))?,
            )?;
            let settings = serde_json::json!({"ffmpeg_dir": "C:/Tools"});
            assert_eq!(
                activate_at(&root, std::slice::from_ref(&ffmpeg_id), &settings)?,
                ["ffmpeg"]
            );
            let original = fs::read(root.join("active.json"))?;
            fs::write(directory.join(filename("ffprobe")), b"corrupted")?;
            assert!(activate_at(&root, &[ffmpeg_id], &settings).is_err());
            assert_eq!(fs::read(root.join("active.json"))?, original);
            Ok(())
        })();
        let _ = fs::remove_dir_all(root);
        result
    }
}
