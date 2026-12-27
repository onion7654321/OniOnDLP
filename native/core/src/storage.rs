use rusqlite::{Connection, params};
use serde_json::{Value, json};
use std::{
    env, fs, io,
    path::{Path, PathBuf},
    sync::atomic::{AtomicU64, Ordering},
    time::{Duration, SystemTime, UNIX_EPOCH},
};

static TEMP_COUNTER: AtomicU64 = AtomicU64::new(0);

pub fn unique_temp_path(dir: &Path, prefix: &str) -> PathBuf {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let seq = TEMP_COUNTER.fetch_add(1, Ordering::Relaxed);
    dir.join(format!("{prefix}.{}.{nanos}.{seq}.tmp", std::process::id()))
}

pub type Error = Box<dyn std::error::Error>;
pub type Result<T> = std::result::Result<T, Error>;

pub fn home() -> PathBuf {
    env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" })
        .map(PathBuf::from)
        .unwrap_or_default()
}

pub fn data_root() -> PathBuf {
    env::var_os("APPDATA")
        .filter(|value| !value.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home().join(".config"))
}

pub fn app_dir() -> PathBuf {
    data_root().join("Vocaflop")
}

fn existing_file(name: &str) -> PathBuf {
    let current = app_dir().join(name);
    if current.exists() {
        return current;
    }
    let legacy = data_root().join("ClipForge").join(name);
    if legacy.is_file() { legacy } else { current }
}

pub fn settings() -> Value {
    let mut defaults = json!({
        "download_dir": home().join("Downloads"), "ask_folder": false, "max_size_mb": 2048,
        "parallel_jobs": 1, "playlist_max_videos": 100, "stream_limit_minutes": 60,
        "theme": "light", "video_preview": false, "check_updates": true, "tools_dir": "",
        "ffmpeg_dir": "", "deno_dir": "", "app_update_manifest": "",
        "cookies_browser": "none", "use_browser_cookies": false, "cookies_file": ""
    });
    let saved: Value = fs::read(existing_file("settings.json"))
        .ok()
        .and_then(|contents| serde_json::from_slice(&contents).ok())
        .unwrap_or_default();
    if let Some(saved) = saved.as_object() {
        let defaults = defaults.as_object_mut().expect("settings object");
        for (name, value) in saved {
            if defaults
                .get(name)
                .is_none_or(|default| same_type(default, value))
            {
                defaults.insert(name.clone(), value.clone());
            }
        }
    }
    defaults
}

fn same_type(current: &Value, value: &Value) -> bool {
    (current.is_boolean() && value.is_boolean())
        || (current.is_string() && value.is_string())
        || (current.is_i64() && value.is_i64())
}

pub fn text<'a>(settings: &'a Value, key: &str) -> &'a str {
    settings[key].as_str().unwrap_or_default().trim()
}

pub fn count(settings: &Value, key: &str) -> u64 {
    settings[key].as_u64().unwrap_or_default()
}

pub fn expand_home(path: &str) -> PathBuf {
    if path == "~" {
        home()
    } else if let Some(rest) = path.strip_prefix("~/").or_else(|| path.strip_prefix("~\\")) {
        home().join(rest)
    } else {
        PathBuf::from(path)
    }
}

pub fn save_settings(patch: &Value) -> Result<Value> {
    let mut current = settings();
    for (key, value) in patch.as_object().ok_or("Invalid settings.")? {
        if current
            .get(key)
            .is_some_and(|previous| same_type(previous, value))
        {
            current[key] = value.clone();
        }
    }
    let dir = app_dir();
    fs::create_dir_all(&dir)?;
    let temporary = unique_temp_path(&dir, "settings.native");
    let result = (|| -> Result<()> {
        use std::io::Write;
        let mut file = fs::OpenOptions::new()
            .create_new(true)
            .write(true)
            .open(&temporary)?;
        serde_json::to_writer_pretty(&mut file, &current)?;
        file.write_all(b"\n")?;
        file.sync_all()?;
        drop(file);
        fs::rename(&temporary, dir.join("settings.json"))?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    result?;
    Ok(current)
}

fn connection() -> Result<Connection> {
    let target = app_dir().join("history.sqlite3");
    if let Some(parent) = target.parent() {
        fs::create_dir_all(parent)?;
    }
    let legacy = existing_file("history.sqlite3");
    if legacy != target {
        // SQLite's own export includes committed rows in a legacy WAL.
        let old = Connection::open_with_flags(legacy, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)?;
        migrate_history(&old, &target)?;
    }
    let mut db = Connection::open(&target)?;
    db.busy_timeout(Duration::from_secs(8))?;
    let transaction = db.transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
    transaction.execute_batch(
        "CREATE TABLE IF NOT EXISTS downloads (
        id TEXT PRIMARY KEY, created_at TEXT NOT NULL, finished_at TEXT, url TEXT NOT NULL,
        title TEXT, kind TEXT NOT NULL, quality TEXT NOT NULL, folder TEXT NOT NULL,
        status TEXT NOT NULL, files TEXT NOT NULL DEFAULT '[]', error TEXT NOT NULL DEFAULT '',
        log TEXT NOT NULL DEFAULT '', mode TEXT NOT NULL DEFAULT 'video',
        start_seconds INTEGER, end_seconds INTEGER
    );",
    )?;
    let columns = {
        let mut statement = transaction.prepare("PRAGMA table_info(downloads)")?;
        statement
            .query_map([], |row| row.get::<_, String>(1))?
            .collect::<rusqlite::Result<Vec<_>>>()?
    };
    for (column, alter) in [
        (
            "log",
            "ALTER TABLE downloads ADD COLUMN log TEXT NOT NULL DEFAULT ''",
        ),
        (
            "mode",
            "ALTER TABLE downloads ADD COLUMN mode TEXT NOT NULL DEFAULT 'video'",
        ),
        (
            "start_seconds",
            "ALTER TABLE downloads ADD COLUMN start_seconds INTEGER",
        ),
        (
            "end_seconds",
            "ALTER TABLE downloads ADD COLUMN end_seconds INTEGER",
        ),
    ] {
        if !columns.iter().any(|current| current == column) {
            transaction.execute_batch(alter)?;
        }
    }
    transaction.commit()?;
    Ok(db)
}

fn migrate_history(legacy: &Connection, target: &Path) -> Result<()> {
    let temporary = unique_temp_path(
        target.parent().unwrap_or_else(|| Path::new(".")),
        "history.native",
    );
    let result = (|| -> Result<()> {
        legacy.execute("VACUUM INTO ?1", [temporary.to_string_lossy().as_ref()])?;
        match fs::hard_link(&temporary, target) {
            Ok(()) => Ok(()),
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => Ok(()),
            Err(error) => Err(error.into()),
        }
    })();
    let _ = fs::remove_file(temporary);
    result
}

pub fn history_rows(offset: u64) -> Result<Vec<Value>> {
    let db = connection()?;
    let mut statement = db.prepare(
        "SELECT id, created_at, url, title, kind, quality, folder,
        status, files, error, log, mode, start_seconds, end_seconds FROM downloads
        ORDER BY created_at DESC, rowid DESC LIMIT 101 OFFSET ?1",
    )?;
    let rows = statement.query_map([offset], |row| {
        let files: String = row.get(8)?;
        Ok(json!({
            "id": row.get::<_, String>(0)?, "created_at": row.get::<_, String>(1)?,
            "url": row.get::<_, String>(2)?, "title": row.get::<_, Option<String>>(3)?,
            "kind": row.get::<_, String>(4)?, "quality": row.get::<_, String>(5)?,
            "folder": row.get::<_, String>(6)?, "status": row.get::<_, String>(7)?,
            "files": serde_json::from_str::<Vec<String>>(&files).unwrap_or_default(),
            "error": row.get::<_, String>(9)?, "log": row.get::<_, String>(10)?,
            "mode": row.get::<_, String>(11)?, "start_seconds": row.get::<_, Option<i64>>(12)?,
            "end_seconds": row.get::<_, Option<i64>>(13)?
        }))
    })?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

pub fn start_history(job: &crate::media::Job) -> Result<()> {
    connection()?.execute(
        "INSERT INTO downloads (id, created_at, url, title, kind, quality,
        folder, status, mode, start_seconds, end_seconds)
        VALUES (?1, datetime('now', 'localtime'), ?2, ?3, ?4, ?5, ?6, 'Downloading', ?7, ?8, ?9)
        ON CONFLICT(id) DO UPDATE SET status='Downloading', finished_at=NULL, error=''",
        params![
            job.id,
            job.url,
            job.title,
            job.kind,
            job.quality.to_string(),
            job.folder,
            job.mode,
            job.start,
            job.end
        ],
    )?;
    Ok(())
}

pub fn finish_history(id: &str, result: &Value) -> Result<()> {
    let log = result["log"].as_str().unwrap_or_default();
    let start = log.ceil_char_boundary(log.len().saturating_sub(50_000));
    connection()?.execute(
        "UPDATE downloads SET status=?2, files=?3, error=?4, log=?5,
        finished_at=datetime('now', 'localtime') WHERE id=?1",
        params![
            id,
            text(result, "status"),
            result["files"].to_string(),
            text(result, "error"),
            &log[start..]
        ],
    )?;
    Ok(())
}

pub fn remove_history(id: Option<&str>) -> Result<()> {
    let db = connection()?;
    if let Some(id) = id {
        db.execute("DELETE FROM downloads WHERE id=?1", [id])?;
    } else {
        db.execute("DELETE FROM downloads", [])?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unique_temp_path_never_collides_across_calls() {
        let dir = Path::new("/tmp");
        let a = unique_temp_path(dir, "settings.native");
        let b = unique_temp_path(dir, "settings.native");
        assert_ne!(a, b);
        assert!(a.to_string_lossy().ends_with(".tmp"));
        assert!(b.to_string_lossy().ends_with(".tmp"));
    }
}
