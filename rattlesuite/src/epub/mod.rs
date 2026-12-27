//! EPUB 2/3 import. Only the archive can supply bytes; hrefs never reach the OS.
mod metadata;
mod navigation;
mod package;

use crate::archive::Archive;
use crate::model::{Block, Book, Chapter, Figure, Position};
use crate::prose;
use crate::xml::{self, Event, local};
use navigation::Index;
use package::Package;

pub use metadata::fill_missing;

const ENTRY_LIMIT: usize = 8 * 1024 * 1024;
const BOOK_LIMIT: usize = 64 * 1024 * 1024;
const PATH_LIMIT: usize = 4096;
const MAX_LINKS: usize = 16_384;

fn diagnostic(s: &str) -> String {
    let end = s.floor_char_boundary(240);
    metadata::clean(&s[..end])
}

// Each read is charged, including repeated spine references, nav and cover
// wrappers. The ZIP reader separately bounds each inflation before allocation.
struct Source<'a> {
    archive: &'a Archive,
    left: usize,
}

impl Source<'_> {
    fn bytes(&mut self, path: &str) -> Result<Vec<u8>, String> {
        let bytes = self.archive.read(path).map_err(|e| {
            format!(
                "Cannot read EPUB member {}: {}",
                diagnostic(path),
                diagnostic(&e)
            )
        })?;
        if bytes.len() > ENTRY_LIMIT || bytes.len() > self.left {
            return Err(format!(
                "EPUB text exceeds the reading limit at {}",
                diagnostic(path)
            ));
        }
        self.left -= bytes.len();
        Ok(bytes)
    }

    fn text(&mut self, path: &str) -> Result<String, String> {
        String::from_utf8(self.bytes(path)?)
            .map_err(|_| format!("EPUB member {} is not UTF-8", diagnostic(path)))
    }

    fn required(&mut self, path: &str, root: &str) -> Result<Vec<Event>, String> {
        let raw = self.text(path)?;
        document(&raw, root).map_err(|e| {
            format!(
                "Invalid EPUB {root} at {}: {}",
                diagnostic(path),
                diagnostic(&e)
            )
        })
    }

    // Broken or absent navigation XML is recoverable. Archive integrity and
    // reading-limit errors, however, are not silently turned into missing data.
    fn optional(&mut self, path: &str) -> Result<Vec<Event>, String> {
        if path.is_empty() || !self.archive.contains(path) {
            return Ok(Vec::new());
        }
        let bytes = self.bytes(path)?;
        match String::from_utf8(bytes) {
            Ok(raw) => Ok(document(&raw, "").unwrap_or_default()),
            Err(_) => Ok(Vec::new()),
        }
    }
}

// XML scanning is also used for lenient HTML. Package, container and navigation
// parsing depend on one balanced tree, including when a publisher uses prefixes.
fn document(raw: &str, root: &str) -> Result<Vec<Event>, String> {
    let events = xml::scan(raw.trim_start_matches('\u{feff}'))?;
    let mut stack = Vec::new();
    let mut seen = false;
    let mut nodes = 0usize;
    for event in &events {
        match event {
            Event::Open(tag, _) => {
                if stack.is_empty() {
                    if seen || (!root.is_empty() && local(tag) != root) {
                        return Err("Unexpected XML root element".to_string());
                    }
                    seen = true;
                }
                stack.push(tag.as_str());
                nodes += 1;
            }
            Event::Close(tag) => {
                if stack.pop() != Some(tag.as_str()) {
                    return Err("Mismatched XML end tag".to_string());
                }
            }
            Event::Text(text) => {
                if stack.is_empty() && !text.trim().is_empty() {
                    return Err("Text outside XML document".to_string());
                }
                nodes += 1;
            }
        }
        if stack.len() > 256 || nodes > 200_000 {
            return Err("EPUB XML structure exceeds the reading limit".to_string());
        }
    }
    if !seen || !stack.is_empty() {
        return Err("Missing or incomplete XML document".to_string());
    }
    Ok(events)
}

// Given a balanced document and an opening event, return the matching close.
// Callers skip directly to the next sibling, never recursively rescan a tree.
fn end_of(events: &[Event], start: usize) -> usize {
    let mut depth = 0usize;
    for i in start..events.len() {
        match &events[i] {
            Event::Open(_, _) => depth += 1,
            Event::Close(_) => {
                depth -= 1;
                if depth == 0 {
                    return i;
                }
            }
            Event::Text(_) => {}
        }
    }
    events.len()
}

fn words(events: &[Event]) -> String {
    let mut raw = String::new();
    for event in events {
        if let Event::Text(text) = event {
            raw.push_str(text);
        }
    }
    metadata::clean(&raw)
}

fn has(value: &str, token: &str) -> bool {
    value.split_whitespace().any(|word| word == token)
}

// Also cap the number of allocated records and expanded strings. For example,
// many tiny relative image links can each copy a long directory prefix.
struct Budget {
    records: usize,
    bytes: usize,
}

impl Budget {
    fn charge(&mut self, chapter: &Chapter, anchors: &[(String, Position)]) -> Result<(), String> {
        self.records += chapter.blocks.len() + chapter.images.len() + anchors.len();
        self.bytes += chapter.title.len();
        for block in &chapter.blocks {
            self.records += block.emphasis.len();
            self.bytes += block.text.len();
        }
        for image in &chapter.images {
            self.bytes += image.path.len() + image.alt.len();
        }
        for (name, _) in anchors {
            self.bytes += name.len();
        }
        if self.records > 1_000_000 || self.bytes > 96 * 1024 * 1024 {
            return Err("EPUB chapter data exceeds the reading limit".to_string());
        }
        Ok(())
    }
}

fn prepare(ch: &mut Chapter, cover: &str, number: usize) -> bool {
    if !cover.is_empty() {
        ch.images.retain(|fig: &Figure| fig.path.as_str() != cover);
    }
    if ch.images.is_empty()
        && (ch.blocks.is_empty() || (ch.blocks.len() == 1 && ch.blocks[0].text.is_empty()))
    {
        return false;
    }
    if ch.blocks.is_empty() {
        ch.blocks.push(Block::default());
    }
    for image in &mut ch.images {
        if image.block >= ch.blocks.len() {
            image.block = ch.blocks.len() - 1;
            image.byte = ch.blocks[image.block].text.len();
        }
    }
    if ch.title.is_empty() {
        ch.title = format!("Section {number}");
    }
    true
}

fn chapters(src: &mut Source<'_>, pkg: &Package, book: &mut Book) -> Result<Index, String> {
    let mut index = Index::default();
    let mut used = Budget {
        records: 0,
        bytes: 0,
    };
    for id in &pkg.spine {
        let Some(item) = pkg.items.get(id) else {
            return Err(format!("Unknown spine item {}", diagnostic(id)));
        };
        let path = item.path.as_str();
        if path.is_empty() {
            return Err(format!(
                "Spine item {} needs a valid local href",
                diagnostic(id)
            ));
        }
        let (mut chapter, anchors) = if item.is_text() {
            let raw = src.text(path)?;
            prose::chapter(&raw, path).map_err(|e| {
                format!(
                    "Cannot parse EPUB chapter {}: {}",
                    diagnostic(path),
                    diagnostic(&e)
                )
            })?
        } else if item.mime.starts_with("image/") {
            if !src.archive.contains(path) {
                return Err(format!("Missing EPUB spine image {}", diagnostic(path)));
            }
            let mut plate = Chapter::default();
            plate.images.push(Figure {
                path: path.to_string(),
                ..Figure::default()
            });
            (plate, Vec::new())
        } else {
            continue;
        };
        let number = book.chapters.len();
        if prepare(&mut chapter, &book.cover, number + 1) {
            used.charge(&chapter, &anchors)?;
            index.add(path, number, &chapter, anchors);
            book.chapters.push(chapter);
        }
    }
    if book.chapters.is_empty() {
        return Err("This EPUB has no readable pages".to_string());
    }
    Ok(index)
}

pub fn load(archive: &Archive, name: &str) -> Result<Book, String> {
    let mut src = Source {
        archive,
        left: BOOK_LIMIT,
    };
    let mut book = Book::default();
    let pkg = package::read(&mut src, &mut book)?;
    let index = chapters(&mut src, &pkg, &mut book)?;
    navigation::read(&mut src, &pkg, &index, &mut book)?;
    fill_missing(&mut book, name);
    Ok(book)
}
