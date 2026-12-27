//! v1: magic, settings, last path, watched paths, entries, checksum. Integers
//! (including lengths and flags) are little-endian u64. Strings are counted
//! UTF-8 bytes, vectors are counted records. No delimiter escaping is needed.

use super::identity::{BASIS, hash};
use crate::model::{Entry, Library, Mark, Position, Settings};

pub(super) const LIMIT: usize = 32 * 1024 * 1024;

fn word(out: &mut Vec<u8>, n: usize) {
    out.extend_from_slice(&(n as u64).to_le_bytes());
}

fn text(out: &mut Vec<u8>, s: &str) -> Option<()> {
    word(out, s.len());
    if out.len() > LIMIT || s.len() > LIMIT - out.len() {
        return None;
    }
    out.extend_from_slice(s.as_bytes());
    Some(())
}

fn position(out: &mut Vec<u8>, p: Position) {
    word(out, p.chapter);
    word(out, p.block);
    word(out, p.byte);
}

fn marks(out: &mut Vec<u8>, items: &[Mark]) -> Option<()> {
    word(out, items.len());
    for mark in items {
        position(out, mark.pos);
        text(out, &mark.text)?;
        text(out, &mark.note)?;
    }
    Some(())
}

pub(super) fn encode(lib: &Library) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    out.extend_from_slice(b"REABOOK\x01");
    let s = lib.settings;
    for n in [
        s.width,
        s.margin,
        s.indent,
        s.gap,
        s.spacing,
        s.theme,
        s.focus as usize,
    ] {
        word(&mut out, n);
    }
    text(&mut out, &lib.last)?;
    word(&mut out, lib.watched.len());
    for path in &lib.watched {
        text(&mut out, path)?;
    }
    word(&mut out, lib.entries.len());
    for entry in &lib.entries {
        if entry.percent > 100 {
            return None;
        }
        text(&mut out, &entry.path)?;
        text(&mut out, &entry.title)?;
        text(&mut out, &entry.author)?;
        text(&mut out, &entry.fingerprint)?;
        position(&mut out, entry.pos);
        word(&mut out, entry.percent as usize);
        word(&mut out, entry.hidden as usize);
        marks(&mut out, &entry.bookmarks)?;
        marks(&mut out, &entry.annotations)?;
    }
    if out.len() > LIMIT - 8 {
        return None;
    }
    let checksum = hash(BASIS, &out);
    out.extend_from_slice(&checksum.to_le_bytes());
    Some(out)
}

struct Input<'a> {
    rest: &'a [u8],
}

impl<'a> Input<'a> {
    fn take(&mut self, n: usize) -> Option<&'a [u8]> {
        if n > self.rest.len() {
            return None;
        }
        let (head, tail) = self.rest.split_at(n);
        self.rest = tail;
        Some(head)
    }

    fn word(&mut self) -> Option<usize> {
        let mut data = [0u8; 8];
        data.copy_from_slice(self.take(8)?);
        usize::try_from(u64::from_le_bytes(data)).ok()
    }

    fn flag(&mut self) -> Option<bool> {
        match self.word()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }

    fn text(&mut self) -> Option<String> {
        let size = self.word()?;
        Some(std::str::from_utf8(self.take(size)?).ok()?.to_string())
    }

    fn position(&mut self) -> Option<Position> {
        Some(Position {
            chapter: self.word()?,
            block: self.word()?,
            byte: self.word()?,
        })
    }

    fn marks(&mut self) -> Option<Vec<Mark>> {
        let mut items = Vec::new();
        let count = self.word()?;
        for _ in 0..count {
            items.push(Mark {
                pos: self.position()?,
                text: self.text()?,
                note: self.text()?,
            });
        }
        Some(items)
    }
}

// Validate before returning any state. Never reserve space based on an
// unchecked record count or length, even in a file with a valid checksum.
pub(super) fn decode(bytes: &[u8]) -> Option<Library> {
    if bytes.len() > LIMIT || bytes.len() < 16 || !bytes.starts_with(b"REABOOK\x01") {
        return None;
    }
    let (payload, end) = bytes.split_at(bytes.len() - 8);
    let mut check = [0u8; 8];
    check.copy_from_slice(end);
    if hash(BASIS, payload) != u64::from_le_bytes(check) {
        return None;
    }
    let mut input = Input {
        rest: &payload[8..],
    };
    let settings = Settings {
        width: input.word()?,
        margin: input.word()?,
        indent: input.word()?,
        gap: input.word()?,
        spacing: input.word()?,
        theme: input.word()?,
        focus: input.flag()?,
    };
    let last = input.text()?;
    let mut watched = Vec::new();
    let watch_count = input.word()?;
    for _ in 0..watch_count {
        watched.push(input.text()?);
    }
    let mut entries = Vec::new();
    let entry_count = input.word()?;
    for _ in 0..entry_count {
        let path = input.text()?;
        let title = input.text()?;
        let author = input.text()?;
        let fingerprint = input.text()?;
        let pos = input.position()?;
        let percent = input.word()?;
        if percent > 100 {
            return None;
        }
        entries.push(Entry {
            path,
            title,
            author,
            fingerprint,
            pos,
            percent: percent as u8,
            hidden: input.flag()?,
            bookmarks: input.marks()?,
            annotations: input.marks()?,
        });
    }
    if !input.rest.is_empty() {
        return None;
    }
    Some(Library {
        settings,
        entries,
        last,
        watched,
    })
}

fn quote(out: &mut String, value: &str) {
    out.push('"');
    for c in value.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            '\x08' => out.push_str("\\b"),
            '\x0c' => out.push_str("\\f"),
            _ if c < ' ' => out.push_str(&format!("\\u{:04x}", c as u32)),
            _ => out.push(c),
        }
    }
    out.push('"');
}

// Like the original catalogue export: sorted absolute paths, visible books
// only, integer percentages. Never export private notes, bookmarks or IDs.
pub(super) fn progress(lib: &Library) -> Result<String, String> {
    let mut rows: Vec<(&str, u8)> = Vec::new();
    for entry in &lib.entries {
        if !entry.hidden && entry.path.starts_with('/') {
            rows.push((entry.path.as_str(), entry.percent));
        }
    }
    rows.sort_unstable();
    let mut out = String::from("{");
    let mut previous = "";
    for (path, percent) in rows {
        if previous == path {
            return Err("Duplicate visible library path".to_string());
        }
        if !previous.is_empty() {
            out.push(',');
        }
        quote(&mut out, path);
        out.push(':');
        out.push_str(&percent.to_string());
        previous = path;
    }
    out.push('}');
    Ok(out)
}
