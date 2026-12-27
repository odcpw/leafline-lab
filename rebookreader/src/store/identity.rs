//! Resolve a book against stored locations without confusing a copy with a
//! move. The content key excludes mutable metadata and filename guesses.

use crate::model::{Book, Entry, Library, Position};
use std::fs::{self, OpenOptions};
use std::io::{ErrorKind, Read};
use std::os::unix::fs::OpenOptionsExt;

// FNV-1a/64. Stable across targets; not collision-resistant or authentication.
pub(super) const BASIS: u64 = 0xcbf29ce484222325;

pub(super) fn hash(mut state: u64, data: &[u8]) -> u64 {
    for &byte in data {
        state = (state ^ byte as u64).wrapping_mul(0x100000001b3);
    }
    state
}

fn count(state: u64, n: usize) -> u64 {
    hash(state, &(n as u64).to_le_bytes())
}

fn field(state: u64, s: &str) -> u64 {
    hash(count(state, s.len()), s.as_bytes())
}

// An image-only EPUB can have exactly the same internal filenames as another
// one. The Book model lacks image bytes, so hash the actual local file in
// bounded chunks for these books only. Don't open links or special files.
fn image_file(path: &str) -> Option<u64> {
    const LIMIT: u64 = 256 * 1024 * 1024;
    let info = fs::symlink_metadata(path).ok()?;
    if !info.is_file() || info.len() > LIMIT || info.len() == 0 {
        return None;
    }
    let mut file = OpenOptions::new()
        .read(true)
        .custom_flags(super::O_NOFOLLOW | super::O_NONBLOCK)
        .open(path)
        .ok()?;
    if !file.metadata().ok()?.is_file() {
        return None;
    }
    let mut buffer = [0u8; 16384];
    let mut left = info.len();
    let mut value = BASIS;
    while left > 0 {
        let n = file.read(&mut buffer).ok()?;
        if n == 0 || n as u64 > left {
            return None;
        }
        value = hash(value, &buffer[..n]);
        left -= n as u64;
    }
    if file.metadata().ok()?.len() != info.len() {
        return None;
    }
    Some(value)
}

fn fingerprint(path: &str, book: &Book) -> (String, bool) {
    let mut value = count(BASIS, book.chapters.len());
    let mut has_text = false;
    let mut has_images = false;
    for chapter in &book.chapters {
        value = count(value, chapter.blocks.len());
        for block in &chapter.blocks {
            has_text = has_text || !block.text.is_empty();
            value = field(value, &block.text);
        }
        has_images = has_images || !chapter.images.is_empty();
    }
    if has_text {
        return (format!("text1-{:016x}", value), true);
    }
    if has_images && path.starts_with('/') {
        if let Some(digest) = image_file(path) {
            return (format!("file1-{:016x}", digest), true);
        }
    }
    // No usable content identity. Metadata alone must never move a history.
    value = field(field(value, &book.title), &book.author);
    for chapter in &book.chapters {
        for figure in &chapter.images {
            value = field(field(value, &figure.path), &figure.alt);
        }
    }
    (format!("local1-{:016x}", value), false)
}

fn existing(lib: &Library, path: &str, fingerprint: &str, movable: bool) -> Option<usize> {
    let mut missing = None;
    let mut ambiguous = false;
    for (index, entry) in lib.entries.iter().enumerate() {
        if entry.fingerprint != fingerprint {
            continue;
        }
        if entry.path == path {
            return Some(index);
        }
        if movable && path.starts_with('/') && entry.path.starts_with('/') {
            if let Err(e) = fs::metadata(&entry.path) {
                // Permission, I/O and other errors aren't evidence of a move.
                if e.kind() == ErrorKind::NotFound {
                    ambiguous = missing.is_some();
                    missing = Some(index);
                }
            }
        }
    }
    // Multiple missing copies have indistinguishable content. Preserve the old
    // records rather than lending one copy's private annotations to another.
    if ambiguous { None } else { missing }
}

fn clamp(book: &Book, pos: Position) -> Position {
    if book.chapters.is_empty() {
        return book.start;
    }
    let chapter = pos.chapter.min(book.chapters.len() - 1);
    let blocks = &book.chapters[chapter].blocks;
    if blocks.is_empty() {
        return Position {
            chapter,
            block: 0,
            byte: 0,
        };
    }
    let block = pos.block.min(blocks.len() - 1);
    let byte = blocks[block].text.floor_char_boundary(pos.byte);
    Position {
        chapter,
        block,
        byte,
    }
}

fn resolve(lib: &mut Library, path: &str, book: &Book, opened: bool) -> usize {
    let (key, movable) = fingerprint(path, book);
    let found = existing(lib, path, &key, movable);
    let index = match found {
        Some(i) => i,
        None => {
            let i = lib.entries.len();
            lib.entries.push(Entry {
                fingerprint: key,
                pos: book.start,
                ..Entry::default()
            });
            i
        }
    };
    // A different book at an existing location keeps a separate history. Hide
    // the displaced record, don't delete its marks or conflate its progress.
    for (i, entry) in lib.entries.iter_mut().enumerate() {
        if i != index && entry.path == path {
            entry.hidden = true;
        }
    }
    let entry = &mut lib.entries[index];
    if opened || (!entry.path.is_empty() && lib.last == entry.path) {
        lib.last = path.to_string();
    }
    if opened {
        entry.hidden = false;
    }
    entry.path = path.to_string();
    entry.title = book.title.clone();
    entry.author = book.author.clone();
    if found.is_some() {
        entry.pos = clamp(book, entry.pos);
        for mark in &mut entry.bookmarks {
            mark.pos = clamp(book, mark.pos);
        }
        for mark in &mut entry.annotations {
            mark.pos = clamp(book, mark.pos);
        }
    }
    index
}

/// An explicit open restores a hidden book and makes it the resume target.
pub fn attach(lib: &mut Library, path: &str, book: &Book) -> usize {
    resolve(lib, path, book, true)
}

/// A rescan does not reopen removed books or change the user's reading order.
pub fn discover(lib: &mut Library, path: &str, book: &Book) -> usize {
    resolve(lib, path, book, false)
}
