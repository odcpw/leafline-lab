//! Reader-only metadata: never change prose, anchors or fingerprint inputs.
use crate::model::Book;
use crate::xml::{self, Event};

pub(super) fn clean(s: &str) -> String {
    let mut result = String::new();
    let mut gap = false;
    for c in s.chars() {
        if c.is_whitespace() {
            gap = true;
        } else if !c.is_control() {
            if gap && !result.is_empty() {
                result.push(' ');
            }
            result.push(c);
            gap = false;
        }
    }
    result
}

// Dublin Core descriptions often contain an escaped HTML fragment. Only that
// field, not titles or TOC labels, gets a second markup pass.
pub(super) fn description(raw: &str) -> String {
    if raw.contains('<') || raw.contains('&') {
        // The scanner accepts a single document element. A blurb can mix
        // text nodes with multiple sibling paragraphs, or be just an entity.
        let wrapped = format!("<description>{raw}</description>");
        if let Ok(events) = xml::scan(&wrapped) {
            let mut text = String::new();
            for event in events {
                if let Event::Text(value) = event {
                    text.push_str(&value);
                    text.push(' ');
                }
            }
            return clean(&text).chars().take(3000).collect();
        }
    }
    raw.chars().take(3000).collect()
}

pub(super) fn unknown(s: &str) -> bool {
    matches!(
        s.trim().to_ascii_lowercase().as_str(),
        "" | "unknown"
            | "unknown author"
            | "unknown title"
            | "author unknown"
            | "untitled"
            | "untitled book"
            | "untitled document"
            | "no title"
            | "no author"
            | "n/a"
            | "none"
            | "null"
            | "-"
    )
}

fn digits(s: &str) -> bool {
    !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit())
}

pub(super) fn weak_title(s: &str) -> bool {
    let lower = s.to_ascii_lowercase();
    if unknown(s) || lower.ends_with(".txt") {
        return true;
    }
    if let Some(rest) = lower.strip_prefix("pg") {
        if digits(rest) {
            return true;
        }
    }
    if s.len() >= 32 && s.len() <= 64 && s.bytes().all(|b| b.is_ascii_hexdigit()) {
        return true;
    }
    // Legacy IDs such as pandp12, not numeric titles such as 1984.
    let mut n = 0usize;
    while n < s.len() && s.as_bytes()[n].is_ascii_lowercase() {
        n += 1;
    }
    n >= 2 && n <= 10 && s.len() >= n + 2 && s.len() <= n + 6 && digits(&s[n..])
}

fn key(s: &str) -> String {
    let mut result = String::new();
    for c in s.chars() {
        if c.is_alphanumeric() {
            for lower in c.to_lowercase() {
                result.push(lower);
            }
        }
    }
    result
}

fn plausible_name(s: &str) -> bool {
    let count = s.split_whitespace().count();
    if count < 2 || count > 7 || unknown(s) {
        return false;
    }
    for c in s.chars() {
        if !c.is_alphabetic() && !" .,’'-".contains(c) {
            return false;
        }
    }
    for word in s.to_ascii_lowercase().split_whitespace() {
        if matches!(
            word,
            "and" | "the" | "of" | "in" | "a" | "volume" | "book" | "chapter" | "part"
        ) {
            return false;
        }
    }
    true
}

fn tag(s: &str) -> bool {
    let lower = s.to_ascii_lowercase();
    if let Some(version) = lower.strip_prefix('v') {
        return version.split('.').all(|piece: &str| digits(piece));
    }
    matches!(
        lower.as_str(),
        "pg" | "project gutenberg" | "epub" | "txt" | "retail"
    )
}

fn filename(name: &str, title: &str, author: &str) -> (String, String) {
    let (dir, file) = name.rsplit_once('/').unwrap_or(("", name));
    let (stem, _) = file.rsplit_once('.').unwrap_or((file, ""));
    let normalized = clean(&stem.replace('_', " "));
    let mut work = normalized.as_str();
    if let Some((id, rest)) = work.split_once('-') {
        if id.parse::<u32>().is_ok()
            && !rest.starts_with(' ')
            && (dir.ends_with("firc/inbox") || (id.len() >= 6 && rest.contains(" - ")))
        {
            work = rest;
        }
    }
    while work.ends_with(']') || work.ends_with(')') {
        let Some(start) = work.rfind(|c: char| c == '[' || c == '(') else {
            break;
        };
        if !tag(&work[start + 1..work.len() - 1]) {
            break;
        }
        work = work[..start].trim_end();
    }
    for sep in [" - ", " – ", " — "] {
        if let Some((a, b)) = work.split_once(sep) {
            let left = a.trim();
            let right = b.trim();
            if key(left) == key(title)
                || key(right) == key(author)
                || (!plausible_name(left) && plausible_name(right))
            {
                if plausible_name(right) && !left.is_empty() {
                    return (left.to_string(), right.to_string());
                }
            } else if plausible_name(left) && !right.is_empty() {
                return (right.to_string(), left.to_string());
            }
        }
    }
    if let Some((book, writer)) = work.rsplit_once(" by ") {
        if plausible_name(writer) {
            return (book.to_string(), writer.to_string());
        }
    }
    (work.to_string(), String::new())
}

// The line is already whitespace-normalized. ASCII case folding preserves byte
// offsets, so non-ASCII book and author names retain their original spelling.
fn gutenberg(line: &str) -> Option<(String, String)> {
    let folded = line.to_ascii_lowercase();
    let text = folded.strip_prefix("the ").unwrap_or(&folded);
    let rest = text.strip_prefix("project gutenberg ")?;
    let (kind, pair) = rest.split_once(" of ")?;
    if !matches!(kind, "ebook" | "e-book" | "etext" | "e-text") {
        return None;
    }
    let (book, writer) = pair.split_once(", by ")?;
    if book.is_empty() || writer.is_empty() {
        return None;
    }
    let start = line.len() - pair.len();
    let name = &line[line.len() - writer.len()..];
    let (author, _) = name.split_once(" (#").unwrap_or((name, ""));
    Some((
        line[start..start + book.len()].to_string(),
        author.to_string(),
    ))
}

// A guessed author cannot be attached to a different work (e.g. a series ad).
fn fill(title: &mut String, author: &mut String, work: String, writer: String) {
    if author.is_empty() && (title.is_empty() || work.is_empty() || key(title) == key(&work)) {
        *author = writer;
    }
    if title.is_empty() {
        *title = work;
    }
}

fn front(lines: &[&str]) -> (String, String) {
    let mut title = String::new();
    let mut author = String::new();
    let mut byline = None;
    let mut previous = String::new();
    let mut left = 16_384usize;
    let mut count = 0usize;
    for &raw in lines {
        if raw.trim().is_empty() {
            continue;
        }
        if raw.len() > left {
            break;
        }
        left -= raw.len();
        count += 1;
        if raw.len() > 512 {
            previous.clear();
            continue;
        }
        let line = clean(raw);
        if line.starts_with("*** START") {
            break;
        }
        if let Some((field, value)) = line.split_once(':') {
            let value = value.trim();
            if !unknown(value) {
                if field.trim().eq_ignore_ascii_case("title")
                    && title.is_empty()
                    && !weak_title(value)
                {
                    title = value.to_string();
                } else if field.trim().eq_ignore_ascii_case("author") && author.is_empty() {
                    author = value.to_string();
                }
            }
        }
        if !title.is_empty() && !author.is_empty() {
            break;
        }
        if count <= 6 {
            if let Some(pair) = gutenberg(&line) {
                byline = Some(pair);
            } else if count <= 4
                && byline.is_none()
                && line.to_ascii_lowercase().starts_with("by ")
                && plausible_name(&line[3..])
                && !previous.is_empty()
                && previous.len() <= 150
                && !previous.ends_with(|c: char| ".:!?".contains(c))
                && !previous.to_ascii_lowercase().starts_with("chapter ")
            {
                byline = Some((previous, line[3..].to_string()));
            }
        }
        previous = line;
    }
    if let Some((work, writer)) = byline {
        fill(&mut title, &mut author, work, writer);
    }
    (title, author)
}

/// Shared by EPUB and text import. Explicit OPF metadata takes precedence over
/// the first 64 blocks, then the filename. Never replace a known value.
pub fn fill_missing(book: &mut Book, name: &str) {
    if book.title.is_empty() || book.author.is_empty() {
        let mut lines = Vec::new();
        for chapter in &book.chapters {
            for block in &chapter.blocks {
                lines.push(block.text.as_str());
                if lines.len() == 64 {
                    break;
                }
            }
            if lines.len() == 64 {
                break;
            }
        }
        let (work, writer) = front(&lines);
        fill(&mut book.title, &mut book.author, work, writer);
    }
    if book.title.is_empty() || book.author.is_empty() {
        let (work, writer) = filename(name, &book.title, &book.author);
        fill(&mut book.title, &mut book.author, work, writer);
    }
    if book.title.is_empty() {
        book.title = "Untitled book".to_string();
    }
}
