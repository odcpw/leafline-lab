//! Reflow keeps original UTF-8 byte coordinates. Only the fit test and first
//! line indent use terminal cells; no copies of the book's lines are stored.

mod clusters;
mod unicode_data;

use crate::model::{Book, Position, Settings};

#[derive(Clone, Copy, Debug)]
pub struct Row {
    pub pos: Position,
    pub end: usize,
    pub indent: usize,
    pub heading: bool,
    pub gap: bool,
    /// Index in Chapter.images. An unlabelled picture can have an empty range.
    pub image: Option<usize>,
}

pub fn cells(s: &str) -> usize {
    if s.is_ascii() {
        return s.len();
    }
    let mut at = 0;
    let mut used = 0;
    while at < s.len() {
        let (end, width) = clusters::next(s, at);
        used += width;
        at = end;
    }
    used
}

// Sanitize even when a label fits. C1 becomes NBSP to preserve byte lengths;
// the layout pass measures the original, but never writes it to the terminal.
fn printable(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut start = 0;
    for (i, c) in s.char_indices() {
        if c.is_control() {
            out.push_str(&s[start..i]);
            out.push(if c.is_ascii() { ' ' } else { '\u{a0}' });
            start = i + c.len_utf8();
        }
    }
    out.push_str(&s[start..]);
    out
}

/// Keep a full-width exact fit. Reserve the last cell for an ellipsis only
/// once we see overflow, without scanning the rest of a long label.
pub fn clip(s: &str, width: usize) -> String {
    if width == 0 {
        return String::new();
    }
    // Every supported cluster occupies no more cells than its UTF-8 bytes.
    if s.len() <= width {
        return printable(s);
    }
    let mut at = 0;
    let mut cut = 0;
    let mut used = 0;
    while at < s.len() {
        let (end, w) = clusters::next(s, at);
        used += w;
        if used > width {
            let mut out = printable(&s[..cut]);
            out.push('…');
            return out;
        }
        if used < width {
            cut = end;
        }
        at = end;
    }
    printable(s)
}

fn title_key(s: &str) -> String {
    let mut key = String::new();
    for c in s.chars() {
        if c.is_alphanumeric() {
            for lower in c.to_lowercase() {
                key.push(lower);
            }
        }
    }
    key
}

fn gap(rows: &mut Vec<Row>, pos: Position, count: usize) {
    for _ in 0..count {
        rows.push(Row {
            pos,
            end: pos.byte,
            indent: 0,
            heading: false,
            gap: true,
            image: None,
        });
    }
}

fn paragraph_gap(rows: &mut Vec<Row>, count: usize) {
    if let Some(last) = rows.last() {
        let mut pos = last.pos;
        pos.byte = last.end;
        gap(rows, pos, count.min(3));
    }
}

// Trim Unicode whitespace only at paragraph edges. An interior NBSP does not
// offer a break, and a space bearing a combining mark isn't a delimiter.
fn trimmed(s: &str) -> (usize, usize) {
    let mut start = 0;
    for c in s.chars() {
        if !c.is_whitespace() || clusters::next(s, start).0 != start + c.len_utf8() {
            break;
        }
        start += c.len_utf8();
    }
    if start == s.len() {
        return (start, start);
    }
    let mut end = s.trim_end().len();
    // A prepended mark can make the first trailing space part of its cluster.
    if end > start && end < s.len() {
        let prefix = &s[..end];
        let prev = prefix.chars().next_back().unwrap();
        end = clusters::next(s, end - prev.len_utf8()).0;
    }
    (start, end)
}

fn space(byte: u8) -> bool {
    byte <= b' ' || byte == 127
}

/// Prefer the last space up to and including the first overflowing cluster.
/// If none fits, split a long word at a cluster boundary. Always make progress
/// even for a single grapheme wider than the entire column.
fn wrap_end(s: &str, start: usize, width: usize) -> usize {
    let mut at = start;
    let mut used = 0;
    let mut last_space = start;
    while at < s.len() {
        let (end, w) = clusters::next(s, at);
        if end == at + 1 && space(s.as_bytes()[at]) {
            last_space = at;
        }
        used += w;
        if used > width && at > start {
            return if last_space > start { last_space } else { at };
        }
        at = end;
    }
    at
}

fn wrap(
    rows: &mut Vec<Row>,
    segment: &str,
    mut pos: Position,
    heading: bool,
    width: usize,
    settings: &Settings,
) {
    let (mut start, limit) = trimmed(segment);
    if start >= limit {
        return;
    }
    let text = &segment[..limit];
    let offset = pos.byte;
    let mut first = true;
    paragraph_gap(rows, settings.gap);
    while start < limit {
        pos.byte = offset + start;
        if !first {
            gap(rows, pos, settings.spacing.min(1));
        }
        let indent = if !heading && pos.byte == 0 {
            settings.indent.min(8).min(width - 2)
        } else {
            0
        };
        let end = wrap_end(text, start, width - indent);
        rows.push(Row {
            pos,
            end: offset + end,
            indent,
            heading,
            gap: false,
            image: None,
        });
        first = false;
        start = end;
        while start < limit
            && space(text.as_bytes()[start])
            && clusters::next(text, start).0 == start + 1
        {
            start += 1;
        }
    }
}

pub fn plate_rows(height: usize) -> usize {
    height * 2 / 3
}

// Start a new page before a plate that cannot fit. Otherwise a partial
// picture at the bottom followed by skipped gap rows would lose the image.
// Limit extra rows to 256 plates per chapter, leaving captions beyond that.
fn place(rows: Vec<Row>, height: usize) -> Vec<Row> {
    let count = plate_rows(height);
    let mut result = Vec::with_capacity(rows.len());
    let mut used = 0;
    for row in rows {
        if used == 0 && row.gap {
            result.push(row);
            continue;
        }
        let image = row.image.unwrap_or(256) < 256;
        if image && used + count + 1 > height {
            gap(&mut result, row.pos, height - used);
            used = 0;
        }
        result.push(row);
        used += 1;
        if image {
            gap(&mut result, row.pos, count);
            used += count;
        }
        if used == height {
            used = 0;
        }
    }
    result
}

/// A zero graphics height keeps the text-only caption path.
pub fn layout(
    book: &Book,
    chapter: usize,
    cols: usize,
    graphics_height: usize,
    settings: &Settings,
) -> Vec<Row> {
    let mut out = Vec::new();
    if chapter >= book.chapters.len() {
        return out;
    }
    let ch = &book.chapters[chapter];
    let width = cols.max(2);
    // Keep image indices stable even if the chapter stores them out of order.
    let mut pictures = Vec::new();
    for index in 0..ch.images.len() {
        let img = &ch.images[index];
        pictures.push((img.block, img.byte, index));
    }
    pictures.sort_unstable();
    let mut picture = 0;
    for block in 0..ch.blocks.len() {
        let b = &ch.blocks[block];
        let text = b.text.as_str();
        let skip_title = block == 0
            && b.heading
            && ch.blocks.len() > 1
            && title_key(text) == title_key(ch.title.as_str());
        let mut pos = Position {
            chapter,
            block,
            byte: 0,
        };
        while picture < pictures.len() && pictures[picture].0 == block {
            let (_, at, index) = pictures[picture];
            picture += 1;
            if at < pos.byte || !text.is_char_boundary(at) {
                continue;
            }
            if !skip_title {
                wrap(
                    &mut out,
                    &text[pos.byte..at],
                    pos,
                    b.heading,
                    width,
                    settings,
                );
            }
            pos.byte = at;
            let alt = ch.images[index].alt.as_str();
            // The prose parser may retain the caption for search. Replace
            // only an actual match; otherwise this is a zero-width anchor.
            let tail = &text[at..];
            let end = if tail.starts_with(alt) {
                at + alt.len()
            } else {
                at
            };
            paragraph_gap(&mut out, settings.gap);
            out.push(Row {
                pos,
                end,
                indent: 0,
                heading: false,
                gap: false,
                image: Some(index),
            });
            pos.byte = end;
        }
        if !skip_title {
            wrap(&mut out, &text[pos.byte..], pos, b.heading, width, settings);
        }
    }
    if graphics_height > 1 && !pictures.is_empty() {
        place(out, graphics_height.min(256))
    } else {
        out
    }
}

/// Upper bound by source coordinates. Leading and trailing spacing rows never
/// become reading anchors, including for a position inside trimmed whitespace.
pub fn line(rows: &[Row], pos: Position) -> usize {
    let mut low = 0;
    let mut high = rows.len();
    while low < high {
        let mid = low + (high - low) / 2;
        let at = rows[mid].pos;
        if at.block < pos.block || (at.block == pos.block && at.byte <= pos.byte) {
            low = mid + 1;
        } else {
            high = mid;
        }
    }
    let mut index = low.saturating_sub(1);
    while index > 0 && rows[index].gap {
        index -= 1;
    }
    if low < rows.len() && rows[low].pos.block == pos.block && rows[index].pos.block < pos.block {
        return low;
    }
    index
}

/// Book::progress counts UTF-8 bytes plus one separator per block. The host
/// decides when the final page is visible and should display 100% instead.
pub fn progress(book: &Book, pos: Position) -> u8 {
    let mut done = 0usize;
    let mut total = 0usize;
    for chapter in 0..book.chapters.len() {
        let blocks = &book.chapters[chapter].blocks;
        for block in 0..blocks.len() {
            let len = blocks[block].text.len();
            if chapter < pos.chapter || (chapter == pos.chapter && block < pos.block) {
                done += len + 1;
            } else if chapter == pos.chapter && block == pos.block {
                done += pos.byte.min(len);
            }
            total += len + 1;
        }
    }
    ((done * 100) / total.max(1)) as u8
}
