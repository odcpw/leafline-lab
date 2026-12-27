//! Private library snapshots and the catalogue's public-format progress export.
//! The host resolves XDG and passes a trusted, app-specific absolute directory.

mod codec;
mod identity;

use crate::model::Library;
pub use identity::{attach, discover};
use std::fs::{self, DirBuilder, File, OpenOptions};
use std::io::{self, ErrorKind, Read, Write};
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt};

// Linux open flags, as in Rattle's library/tests. No special files or final
// symlinks in the store. The parent of the app directory must be trusted too.
const O_DIRECTORY: i32 = 0o200000;
const O_NOFOLLOW: i32 = 0o400000;
const O_NONBLOCK: i32 = 0o4000;

fn app_path(dir: &str) -> Result<&str, String> {
    let path = dir.trim_end_matches('/');
    if !path.starts_with('/')
        || path.contains('\0')
        || path.ends_with("/.")
        || path.ends_with("/..")
    {
        return Err("Expected an absolute app data directory".to_string());
    }
    Ok(path)
}

fn directory(dir: &str, create: bool) -> Result<Option<File>, String> {
    if create {
        DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(dir)
            .map_err(|e| format!("Create library directory: {}", e))?;
    }
    let opened = OpenOptions::new()
        .read(true)
        .custom_flags(O_DIRECTORY | O_NOFOLLOW)
        .open(dir);
    let file = match opened {
        Ok(file) => file,
        Err(e) if !create && e.kind() == ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(format!("Open library directory: {}", e)),
    };
    let info = file
        .metadata()
        .map_err(|e| format!("Check library directory: {}", e))?;
    if info.mode() & 0o022 != 0 {
        return Err("Refusing a group- or world-writable library directory".to_string());
    }
    Ok(Some(file))
}

fn regular_or_missing(path: &str) -> Result<bool, String> {
    match fs::symlink_metadata(path) {
        Ok(info) if info.is_file() => Ok(true),
        Ok(_) => {
            Err("Library and progress must be regular files, not links or devices".to_string())
        }
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(false),
        Err(e) => Err(format!("Check library file: {}", e)),
    }
}

/// Only absence means an empty shelf. In particular a damaged or unknown
/// snapshot must not be silently replaced by a new library on the next save.
pub fn load(dir: &str) -> Result<Library, String> {
    let dir = app_path(dir)?;
    let path = format!("{}/library.v1", dir);
    if directory(dir, false)?.is_none() || !regular_or_missing(&path)? {
        return Ok(Library::default());
    }
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(O_NOFOLLOW | O_NONBLOCK)
        .open(&path)
        .map_err(|e| format!("Open library: {}", e))?;
    let info = file
        .metadata()
        .map_err(|e| format!("Check library: {}", e))?;
    if !info.is_file() || info.mode() & 0o077 != 0 {
        return Err("Expected an owner-only library file".to_string());
    }
    if info.len() > codec::LIMIT as u64 {
        return Err("Oversized library snapshot".to_string());
    }
    let mut data = Vec::new();
    file.take(codec::LIMIT as u64 + 1)
        .read_to_end(&mut data)
        .map_err(|e| format!("Read library: {}", e))?;
    codec::decode(&data)
        .ok_or_else(|| "Invalid, oversized or unsupported library snapshot".to_string())
}

// O_EXCL is the protection here, not guessing a unique name. Never truncate,
// follow or remove another writer's temporary file, including after a crash.
fn temporary(path: &str) -> Result<(String, File), String> {
    let pid = std::process::id();
    for attempt in 0..32 {
        let name = format!("{}.{}.{}.tmp", path, pid, attempt);
        match OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&name)
        {
            Ok(file) => return Ok((name, file)),
            Err(e) if e.kind() == ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(format!("Create private snapshot: {}", e)),
        }
    }
    Err("No free temporary name for library snapshot".to_string())
}

fn commit(mut file: File, name: &str, path: &str, bytes: &[u8]) -> io::Result<()> {
    file.write_all(bytes)?;
    file.sync_all()?;
    drop(file);
    fs::rename(name, path)
}

fn replace(dir: &File, path: &str, bytes: &[u8]) -> Result<(), String> {
    let (name, file) = temporary(path)?;
    if let Err(e) = commit(file, &name, path, bytes) {
        let _ = fs::remove_file(&name);
        return Err(format!("Replace file: {}", e));
    }
    dir.sync_all()
        .map_err(|e| format!("Sync library directory: {}", e))
}

/// Each file is atomically replaced, not a joint transaction. Commit the
/// authoritative snapshot first; a subsequent save also repairs a stale export.
pub fn save(dir: &str, lib: &Library) -> Result<(), String> {
    let dir = app_path(dir)?;
    let data =
        codec::encode(lib).ok_or_else(|| "Invalid or oversized library snapshot".to_string())?;
    let progress = codec::progress(lib)?;
    let handle = directory(dir, true)?.ok_or_else(|| "Missing library directory".to_string())?;
    handle
        .try_lock()
        .map_err(|e| format!("Lock library directory: {}", e))?;
    let state_path = format!("{}/library.v1", dir);
    let export_path = format!("{}/progress.json", dir);
    regular_or_missing(&state_path)?;
    regular_or_missing(&export_path)?;
    replace(&handle, &state_path, &data).map_err(|e| format!("Save library: {}", e))?;
    replace(&handle, &export_path, progress.as_bytes())
        .map_err(|e| format!("Library saved, progress export failed: {}", e))
}
