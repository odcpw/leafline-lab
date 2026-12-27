//! File lifecycle shared by inspect, shelf search and reading. No desktop or
//! network invocations. Artwork is read only through the same bounded archive.
use crate::archive::Archive;
use crate::model::{Book, Library, Mark, Position};
use crate::{art, epub, find, prose};
use std::env;
use std::fs::{self, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::fs::OpenOptionsExt;

pub const SAMPLE: &str = "leafline:willows";
const SAMPLE_FILE: &str = "the-wind-in-the-willows.epub";

pub fn directory(cache: bool) -> Result<String, String> {
    let (key, fallback) = if cache {
        ("XDG_CACHE_HOME", ".cache")
    } else {
        ("XDG_DATA_HOME", ".local/share")
    };
    let mut root = env::var(key).unwrap_or_default();
    if !root.starts_with('/') {
        let home = env::var("HOME").unwrap_or_default();
        if !home.starts_with('/') {
            return Err(format!("Missing absolute {} or HOME", key));
        }
        root = format!("{home}/{fallback}");
    }
    Ok(format!("{root}/rebookreader"))
}

pub fn canonical(path: &str) -> Result<String, String> {
    if path == SAMPLE {
        return Ok(SAMPLE.to_string());
    }
    let real = fs::canonicalize(path).map_err(|_| format!("Cannot open {path}"))?;
    let path = real
        .to_str()
        .ok_or_else(|| "Filename is not UTF-8".to_string())?;
    if path.len() > 4096 || path.chars().any(|c| c.is_control()) {
        return Err("Unsupported filename".to_string());
    }
    Ok(path.to_string())
}

fn sample() -> Result<String, String> {
    // Rattle has no include_bytes!; ship the unmodified book beside the executable.
    let exe = env::current_exe().map_err(|_| "Cannot locate sample".to_string())?;
    let parent = exe
        .parent()
        .ok_or_else(|| "Cannot locate executable directory".to_string())?;
    let dir = parent
        .to_str()
        .ok_or_else(|| "Executable path not UTF-8".to_string())?;
    Ok(format!("{dir}/assets/{SAMPLE_FILE}"))
}

pub struct OpenBook {
    pub book: Book,
    pub archive: Option<Archive>,
}

pub fn open(key: &str) -> Result<OpenBook, String> {
    let path = if key == SAMPLE {
        sample()?
    } else {
        key.to_string()
    };
    let name = path.rsplit('/').next().unwrap_or("");
    let suffix = name.to_ascii_lowercase();
    let txt = name.len() > 4 && suffix.ends_with(".txt");
    if !txt && !(name.len() > 5 && suffix.ends_with(".epub")) {
        return Err("Choose a DRM-free EPUB or a UTF-8 .txt file".to_string());
    }
    let limit: u64 = if txt {
        8 * 1024 * 1024
    } else {
        128 * 1024 * 1024
    };
    let meta =
        fs::metadata(path.as_str()).map_err(|_| "Cannot read file information".to_string())?;
    if !meta.is_file() || meta.len() > limit {
        return Err("Choose a regular book file within the reading limit".to_string());
    }
    // An explicit path was canonicalized before opening. A late symlink or
    // FIFO substitution must not trigger a read from an unexpected stream.
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(0o400000 | 0o4000)
        .open(path.as_str())
        .map_err(|_| "Cannot open book".to_string())?;
    let opened_meta = file
        .metadata()
        .map_err(|_| "Cannot inspect book descriptor".to_string())?;
    if !opened_meta.is_file() || opened_meta.len() > limit {
        return Err("File changed while opening".to_string());
    }
    let mut bytes = Vec::new();
    file.take(limit + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| "Cannot read book".to_string())?;
    if bytes.len() as u64 > limit {
        return Err("Book grew beyond the reading limit".to_string());
    }
    let opened = if txt {
        let text = String::from_utf8(bytes).map_err(|_| "Text is not UTF-8".to_string())?;
        OpenBook {
            book: prose::plain(&text, name)?,
            archive: None,
        }
    } else {
        let archive = Archive::parse(bytes)?;
        let book = epub::load(&archive, name)?;
        OpenBook {
            book,
            archive: Some(archive),
        }
    };
    let b = &opened.book;
    if b.chapters.is_empty() || b.chapters.iter().any(|ch| ch.blocks.is_empty()) {
        return Err("No readable content".to_string());
    }
    Ok(opened)
}

pub fn clamp(book: &Book, p: Position) -> Position {
    let chapter = p.chapter.min(book.chapters.len() - 1);
    let ch = &book.chapters[chapter];
    let block = p.block.min(ch.blocks.len() - 1);
    let text = &ch.blocks[block].text;
    let mut byte = p.byte.min(text.len());
    while !text.is_char_boundary(byte) {
        byte -= 1;
    }
    Position {
        chapter,
        block,
        byte,
    }
}

fn json(s: &str) -> String {
    let mut out = String::from("\"");
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            _ if c < ' ' => out.push_str(&format!("\\u{:04x}", c as u32)),
            _ => out.push(c),
        }
    }
    out.push('"');
    out
}

// Cache identity only; never used to attach notes, authenticate or trust data.
fn tag(data: &[u8]) -> String {
    let mut a = 14695981039346656037u64;
    let mut b = 5381u64;
    for &x in data {
        a = (a ^ x as u64).wrapping_mul(1099511628211);
        b = b.wrapping_mul(33).wrapping_add(x as u64);
    }
    format!("{:016x}{:016x}-{}", a, b, data.len())
}

pub fn cover_bytes(opened: &OpenBook, member: &str) -> Result<Vec<u8>, String> {
    if member.is_empty() {
        return Err("No embedded artwork".to_string());
    }
    let archive = opened
        .archive
        .as_ref()
        .ok_or_else(|| "No embedded artwork".to_string())?;
    archive.read(member)
}

pub fn thumbnail(opened: &OpenBook, rail: bool) -> Result<(String, Option<art::Picture>), String> {
    if opened.book.cover.is_empty() {
        return Ok((String::new(), None));
    }
    let bytes = cover_bytes(opened, &opened.book.cover)?;
    let dir = format!("{}/shelf", directory(true)?);
    let path = format!("{dir}/{}.png", tag(&bytes));
    if let Ok(meta) = fs::symlink_metadata(path.as_str()) {
        if meta.is_file() && meta.len() > 32 {
            let side = if rail { art::covers(&bytes, false, true)?.1 } else { None };
            return Ok((path, side));
        }
    }
    let (pixels, side) = art::covers(&bytes, true, rail)?;
    fs::create_dir_all(dir.as_str())
        .map_err(|_| "Cannot create thumbnail directory".to_string())?;
    let tmp = format!("{path}.{}.tmp", std::process::id());
    let mut f = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(tmp.as_str())
        .map_err(|_| "Cannot create thumbnail".to_string())?;
    let written = f.write_all(&pixels).is_ok();
    drop(f);
    if !written || fs::rename(tmp.as_str(), path.as_str()).is_err() {
        let _ = fs::remove_file(tmp.as_str());
        return Err("Cannot publish thumbnail".to_string());
    }
    Ok((path, side))
}

pub fn inspect(path: &str) -> Result<(), String> {
    let opened = open(&canonical(path)?)?;
    let cover = thumbnail(&opened, false).map(|v| v.0).unwrap_or_default();
    let b = &opened.book;
    println!(
        "{{\"title\":{},\"author\":{},\"description\":{},\"cover_path\":{}}}",
        json(&b.title),
        json(&b.author),
        json(&b.description),
        json(&cover)
    );
    Ok(())
}

pub fn all_search(lib: &Library, idx: usize, current: &Book, query: &str) -> (Vec<Mark>, usize) {
    let mut found = Vec::new();
    let mut skipped = 0;
    if query.trim().is_empty() {
        return (found, 0);
    }
    for (i, entry) in lib.entries.iter().enumerate() {
        if found.len() >= 500 {
            break;
        }
        if entry.hidden {
            continue;
        }
        let hits = if i == idx {
            find::search(current, query, 500 - found.len())
        } else {
            match open(&entry.path) {
                Ok(other) => find::search(&other.book, query, 500 - found.len()),
                Err(_) => {
                    skipped += 1;
                    continue;
                }
            }
        };
        for mut hit in hits {
            hit.note = entry.path.clone();
            found.push(hit);
        }
    }
    (found, skipped)
}
