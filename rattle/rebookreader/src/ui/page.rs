use super::{Frame, Ink, Line, Paper, printable, safe, window};
use crate::flow::{self, Row};
use crate::model::{Block, Book, Entry, Library, Mark, Screen};

fn strip(f: &mut Frame, width: usize, y: usize, first: &str, last: &str, keys: &[&str]) {
    let bar = Line {
        x: 0,
        y,
        width,
        paper: Paper::Panel,
    };
    f.fill(bar);
    let mut area = bar.inset(if width < 45 { 1 } else { 3 });
    let first_len = flow::cells(first);
    area = f.badge(area, Ink::Key, last, first_len);
    f.label(area, Ink::Key, first);
    area = area.skip(first_len + 3);
    for &key in keys {
        let n = flow::cells(key);
        if n > 0 && n <= area.width {
            f.label(area, Ink::Key, key);
            area = area.skip(n + 3);
        }
    }
}

fn section(title: &str) -> (&str, &str) {
    if let Some((number, name)) = title.split_once(": ") {
        let mut numeral = !number.is_empty() && !name.is_empty();
        for c in number.chars() {
            if !c.is_ascii_digit() && !"IVXLCDM".contains(c) {
                numeral = false;
                break;
            }
        }
        if numeral {
            return (number, name);
        }
    }
    ("", title)
}

fn header(f: &mut Frame, line: Line, book: &Book, chapter: usize, rail: bool, tall: bool) {
    let (num, title) = section(&book.chapters[chapter].title);
    let tag = if num.is_empty() {
        format!("SECTION {} / {}", chapter + 1, book.chapters.len())
    } else {
        format!("CHAPTER {}", num)
    };
    let mut room = line;
    if !rail {
        let available = line.width.saturating_sub(flow::cells(&tag) + 3);
        if available >= 10 {
            let book_label = flow::clip(&safe(&book.title), available);
            room = f.badge(line, Ink::Muted, &book_label, flow::cells(&tag));
        }
    }
    f.label(room, Ink::Key, &tag);
    f.label(
        Line {
            y: line.y + 1,
            ..line
        },
        Ink::Title,
        title,
    );
    if tall {
        f.rule(Line {
            y: line.y + 2,
            ..line
        });
    }
}

fn sidebar(
    f: &mut Frame,
    s: &Screen,
    book: &Book,
    width: usize,
    strip_height: usize,
    marks: usize,
    cover_rows: usize,
) {
    let bar = Line {
        x: 0,
        y: strip_height,
        width,
        paper: Paper::Panel,
    };
    for y in strip_height..s.height - 1 {
        let row = Line { y, ..bar };
        f.fill(row);
        f.label(row.skip(width - 1), Ink::Rule, "│");
    }
    let inner = bar.take(width - 1).inset(2);
    // Leave room for a two-line book title on a normal 120-column tile.
    let title = book.title.as_str();
    let mut split = 0;
    if flow::cells(title) > inner.width {
        let mut used = 0;
        for (i, c) in title.char_indices() {
            if c == ' ' {
                split = i;
            }
            used += flow::cells(&title[i..i + c.len_utf8()]);
            if used > inner.width {
                break;
            }
        }
    }
    let y = strip_height + 1 + if book.cover.is_empty() {
        0
    } else {
        cover_rows
    };
    let mut byline = y + 1;
    if split > 0 {
        f.label(Line { y, ..inner }, Ink::Title, &title[..split]);
        f.label(Line { y: y + 1, ..inner }, Ink::Title, &title[split + 1..]);
        byline += 1;
    } else {
        f.label(Line { y, ..inner }, Ink::Title, title);
    }
    f.label(Line { y: byline, ..inner }, Ink::Muted, &book.author);
    f.label(Line { y: y + 4, ..inner }, Ink::Key, "CONTENTS");
    let mut top = y + 6;
    if !book.cover.is_empty() {
        f.label(Line { y: top, ..inner }.skip(1), Ink::Key, "Cover  v");
        top += 1;
    }
    let fallback = book.toc.is_empty();
    let total = if fallback {
        book.chapters.len()
    } else {
        book.toc.len()
    };
    let mut current = if fallback { s.pos.chapter } else { 0 };
    for i in 0..book.toc.len() {
        let p = book.toc[i].1;
        if p.chapter < s.pos.chapter
            || (p.chapter == s.pos.chapter
                && (p.block < s.pos.block || (p.block == s.pos.block && p.byte <= s.pos.byte)))
        {
            current = i;
        }
    }
    let count = s.height - 4 - top;
    let first = window(current, total, count);
    for i in first..(first + count).min(total) {
        let mut row = Line {
            y: top + i - first,
            ..bar.skip(1).take(width - 3)
        };
        let mut ink = Ink::Body;
        if i == current {
            row.paper = Paper::Selection;
            f.fill(row);
            f.label(row, Ink::Key, "▌");
            ink = Ink::Title;
        }
        let title = if fallback {
            &book.chapters[i].title
        } else {
            &book.toc[i].0
        };
        let (num, name) = section(title);
        let mut text = row.skip(2);
        if !num.is_empty() {
            f.label(text.take(4), Ink::Muted, num);
            text = text.skip(5);
        }
        f.label(text, ink, name);
    }
    f.rule(Line {
        y: s.height - 4,
        ..inner
    });
    let row = Line {
        y: s.height - 3,
        ..inner
    };
    let left = f.badge(row, Ink::Muted, &marks.to_string(), 8);
    f.label(left, Ink::Key, "m  Bookmarks");
}

// Per-visible-byte attributes keep overlapping strong, emphasis, saved
// annotations and the active selection independent. Invalid persisted offsets
// never become string boundaries. Look up only the first byte of a scalar.
fn span(bits: &mut [u8], base: usize, start: usize, end: usize, mask: u8) {
    let lo = start.saturating_sub(base);
    let hi = end.saturating_sub(base).min(bits.len());
    for i in lo..hi {
        bits[i] |= mask;
    }
}

fn mark(bits: &mut [u8], row: &Row, item: &Mark, mask: u8) {
    if item.pos.chapter == row.pos.chapter && item.pos.block == row.pos.block {
        let start = item.pos.byte;
        span(
            bits,
            row.pos.byte,
            start,
            start.saturating_add(item.text.len()),
            mask,
        );
    }
}

fn prose(f: &mut Frame, area: Line, block: &Block, row: &Row, entry: &Entry, s: &Screen) {
    let Some(text) = block.text.as_str().get(row.pos.byte..row.end) else {
        return;
    };
    let line = area.skip(row.indent);
    let ink = if row.heading { Ink::Key } else { Ink::Body };
    if text.is_empty() || line.width == 0 {
        return;
    }
    if flow::cells(text) > line.width
        || (block.emphasis.is_empty() && entry.annotations.is_empty() && s.selection.is_none())
    {
        f.label(line, ink, text);
        return;
    }
    let mut bits = vec![0u8; text.len()];
    for &(start, end, strong) in &block.emphasis {
        span(
            &mut bits,
            row.pos.byte,
            start,
            end,
            if strong { 1 } else { 2 },
        );
    }
    for item in &entry.annotations {
        mark(&mut bits, row, item, 4);
    }
    if let Some(item) = &s.selection {
        mark(&mut bits, row, item, 8);
    }
    f.at(line);
    let mut previous = 255u8;
    for (offset, c) in text.char_indices() {
        if !printable(c) {
            continue;
        }
        let flags = bits[offset];
        if previous != flags {
            previous = flags;
            if flags & 12 != 0 {
                f.style(Paper::Selection, Ink::Title);
            } else {
                f.style(Paper::Page, ink);
                if flags & 1 != 0 {
                    f.out.push_str("\x1b[1m");
                }
            }
            if flags & 2 != 0 {
                f.out.push_str("\x1b[3m");
            }
            if flags & 8 != 0 {
                f.out.push_str("\x1b[4m");
            }
        }
        f.out.push(c);
    }
}

// Page counts are per section. A gap that would lead a page is skipped,
// exactly as on a forward page turn; it does not create a blank final page.
fn pages(rows: &[Row], first: usize, height: usize) -> (usize, usize) {
    let mut next = 0;
    let mut count = 0;
    let mut page = 1;
    while next < rows.len() {
        if rows[next].gap {
            next += 1;
        } else {
            count += 1;
            if next <= first {
                page = count;
            }
            next += height;
        }
    }
    (page, count.max(1))
}

fn status(f: &mut Frame, line: Line, s: &Screen, entry: &Entry, pages: (usize, usize), pct: u8) {
    if !s.message.is_empty() {
        f.label(line, Ink::Key, &s.message);
        return;
    }
    let mut marked = "";
    for item in &entry.bookmarks {
        if item.pos == s.pos {
            marked = "  ◆";
            break;
        }
    }
    let (current, total) = pages;
    let compact = line.width < 32;
    let label = if compact {
        format!("{}/{}{}", current, total, marked)
    } else {
        format!("Page {} / {}{}", current, total, marked)
    };
    let percent = if compact {
        format!("{}%", pct)
    } else {
        format!("{}% of book", pct)
    };
    let room = f.badge(line, Ink::Muted, &percent, 3);
    f.label(room, Ink::Muted, &label);
    let middle = room.skip(flow::cells(&label) + 2);
    if middle.width >= 12 {
        let read = middle.width * pct.min(100) as usize / 100;
        f.rule(middle);
        f.label(middle.take(read), Ink::Key, &"━".repeat(read));
    }
}

pub(super) fn draw(f: &mut Frame, s: &Screen, lib: &Library, idx: usize, book: &Book) {
    let prefs = &lib.settings;
    let width = s.cols(prefs);
    let height = s.rows(prefs);
    let rail = s.sidebar(prefs);
    let x = rail + (s.width - rail - width) / 2;
    let top = s.top(prefs);
    let tall = s.height >= 21;
    // Derive all chrome from the same prose rectangle control navigates.
    let running = top - if tall { 4 } else { 3 };
    let strip_height = running - if tall { 1 } else { 0 };
    let area = Line {
        x,
        y: running,
        width,
        paper: Paper::Page,
    };
    let Some(ch) = book.chapters.get(s.pos.chapter) else {
        f.label(Line { y: 0, ..area }, Ink::Muted, "No section available");
        return;
    };
    let entry = &lib.entries[idx];
    let rows = flow::layout(book, s.pos.chapter, width, s.graphics_height(prefs), prefs);
    let first = if rows.is_empty() {
        0
    } else {
        flow::line(&rows, s.pos)
    };
    let end = (first + height).min(rows.len());
    if !prefs.focus {
        let y = strip_height / 2;
        for dy in 0..strip_height {
            if dy != y {
                f.fill(Line {
                    x: 0,
                    y: dy,
                    width: s.width,
                    paper: Paper::Panel,
                });
            }
        }
        let keys = if s.width >= 45 { "?  Keys" } else { "?" };
        let shelf = if s.width >= 66 {
            "l  Bookshelf"
        } else {
            "l  Shelf"
        };
        strip(
            f,
            s.width,
            y,
            "▥  LEAFLINE",
            keys,
            &[shelf, "o  Open book", "Ctrl+K  Commands"],
        );
    }
    if rail > 0 {
        sidebar(f, s, book, rail, strip_height, entry.bookmarks.len(), s.cover_rows(prefs));
    }
    header(f, area, book, s.pos.chapter, rail > 0, tall);
    let mut has_picture = false;
    for i in first..end {
        let row = &rows[i];
        if row.gap {
            continue;
        }
        let line = Line {
            y: top + i - first,
            ..area
        };
        if let Some(index) = row.image {
            let available = (end - i - 1).min(flow::plate_rows(s.graphics_height(prefs)));
            if !has_picture && available > 0 && index < 256 {
                f.plate = Some(crate::preview::Slot {
                    index: Some(index),
                    inline: true,
                    left: x,
                    top: line.y + 1,
                    cols: width,
                    rows: available,
                });
            }
            has_picture = true;
            f.label(line, Ink::Key, "i  ");
            let mut caption = "Illustration";
            if let Some(figure) = ch.images.get(index) {
                if !figure.alt.is_empty() {
                    caption = figure.alt.as_str();
                }
            }
            f.label(line.skip(3), Ink::Muted, caption);
        } else if let Some(block) = ch.blocks.get(row.pos.block) {
            prose(f, line, block, row, entry, s);
        }
    }
    let mut after = end;
    while after < rows.len() && rows[after].gap {
        after += 1;
    }
    let pct = if s.pos.chapter + 1 == book.chapters.len() && after == rows.len() {
        100
    } else {
        flow::progress(book, s.pos)
    };
    let bottom = Line {
        y: s.height - 2,
        ..area
    };
    status(f, bottom, s, entry, pages(&rows, first, height), pct);
    if prefs.focus {
        strip(f, s.width, s.height - 1, "f  Leave focus", "", &[]);
    } else {
        let image = if has_picture { "i  Image" } else { "" };
        strip(
            f,
            s.width,
            s.height - 1,
            "c  Contents",
            "Space  Next →",
            &[
                "/  Find",
                image,
                "b  Mark",
                "m  Bookmarks",
                "f  Focus",
                ",  Settings",
                "H  Notes",
            ],
        );
    }
}
