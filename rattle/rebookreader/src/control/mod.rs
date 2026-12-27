//! Leafline keyboard controller. A key changes the in-memory model and requests
//! at most one host action. No paths are resolved or resources opened here.
use crate::find;
use crate::flow::{self, Row};
use crate::model::{Action, Book, Entry, Library, Mark, Mode, Position, Screen, Settings};

fn start(chapter: usize) -> Position {
    Position {
        chapter,
        block: 0,
        byte: 0,
    }
}

fn before(a: Position, b: Position) -> bool {
    if a.chapter != b.chapter {
        return a.chapter < b.chapter;
    }
    if a.block != b.block {
        return a.block < b.block;
    }
    a.byte < b.byte
}

// A persisted anchor may refer to an older version of this text.
fn clamp(book: &Book, p: Position) -> Position {
    let chapter = p.chapter.min(book.chapters.len().saturating_sub(1));
    let Some(ch) = book.chapters.get(chapter) else {
        return start(0);
    };
    let block = p.block.min(ch.blocks.len().saturating_sub(1));
    let Some(b) = ch.blocks.get(block) else {
        return start(chapter);
    };
    let byte = b.text.as_str().floor_char_boundary(p.byte);
    Position {
        chapter,
        block,
        byte,
    }
}

fn text_at(book: &Book, p: Position) -> &str {
    if let Some(ch) = book.chapters.get(p.chapter) {
        if let Some(b) = ch.blocks.get(p.block) {
            return b.text.as_str();
        }
    }
    ""
}

fn go(s: &mut Screen, book: &Book, target: Position, jump: bool) {
    let p = clamp(book, target);
    if jump && s.history.last() != Some(&s.pos) {
        if s.history.len() >= 64 {
            s.history.remove(0);
        }
        s.history.push(s.pos);
    }
    s.selection = None;
    s.pos = p;
}

fn layout(s: &Screen, book: &Book, opt: &Settings, chapter: usize) -> Vec<Row> {
    if chapter >= book.chapters.len() {
        return Vec::new();
    }
    flow::layout(book, chapter, s.cols(opt), s.graphics_height(opt), opt)
}

// Gaps consume height inside a page but cannot be the anchor of a new page.
fn skip(rows: &[Row], mut i: usize) -> usize {
    while i < rows.len() && rows[i].gap {
        i += 1;
    }
    i
}

fn next(rows: &[Row], line: usize, step: usize) -> usize {
    let mut i = skip(rows, line.saturating_add(step));
    // Co-located illustrations may have just one addressable byte anchor.
    while i < rows.len() && rows[i].pos == rows[line].pos {
        i = skip(rows, i + 1);
    }
    i
}

// Backward pages land on the previous *boundary*, not line - height. After
// scrolling partway through a page this first returns to the top of that page.
fn previous(rows: &[Row], at: usize, height: usize, page: bool) -> Option<Position> {
    if !page {
        let mut i = at;
        while i > 0 {
            i -= 1;
            if !rows[i].gap && (at == rows.len() || rows[i].pos != rows[at].pos) {
                return Some(rows[i].pos);
            }
        }
        return None;
    }
    let mut last = None;
    let mut i = skip(rows, 0);
    while i < at {
        if at == rows.len() || rows[i].pos != rows[at].pos {
            last = Some(rows[i].pos);
        }
        i = next(rows, i, height);
    }
    last
}

fn turn(s: &mut Screen, book: &Book, opt: &Settings, forward: bool, page: bool) {
    let chapter = s.pos.chapter;
    let height = s.rows(opt);
    let rows = layout(s, book, opt, chapter);
    let at = flow::line(&rows, s.pos).min(rows.len());
    s.selection = None;
    if forward {
        let i = next(&rows, at, if page { height } else { 1 });
        if i < rows.len() {
            s.pos = rows[i].pos;
        } else if chapter + 1 < book.chapters.len() {
            s.pos = start(chapter + 1);
        }
    } else if let Some(p) = previous(&rows, at, height, page) {
        s.pos = p;
    } else if chapter > 0 {
        let prev = layout(s, book, opt, chapter - 1);
        s.pos = previous(&prev, prev.len(), height, page).unwrap_or(start(chapter - 1));
    }
}

/// As in the original reader, finishing is based on the last visible page,
/// not whether the first displayed byte is the last byte in the book.
pub fn percentage(s: &Screen, book: &Book, settings: &Settings) -> u8 {
    if book.chapters.is_empty() {
        return 0;
    }
    let pos = clamp(book, s.pos);
    if pos.chapter + 1 == book.chapters.len() {
        let rows = layout(s, book, settings, pos.chapter);
        if next(&rows, flow::line(&rows, pos), s.rows(settings)) >= rows.len() {
            return 100;
        }
    }
    flow::progress(book, pos)
}

// Select the first visible text line only when no explicit range is active.
// Mark.text in an annotation is the actual selected text, never an excerpt.
fn selection(s: &Screen, book: &Book, opt: &Settings) -> Option<Mark> {
    if let Some(active) = &s.selection {
        return Some(active.clone());
    }
    let rows = layout(s, book, opt, s.pos.chapter);
    let at = flow::line(&rows, s.pos);
    let end = at.saturating_add(s.rows(opt)).min(rows.len());
    for i in at..end {
        let r = &rows[i];
        if r.gap || r.image.is_some() {
            continue;
        }
        let text = text_at(book, r.pos).get(r.pos.byte..r.end).unwrap_or("");
        if !text.trim().is_empty() {
            return Some(Mark {
                pos: r.pos,
                text: text.to_string(),
                note: String::new(),
            });
        }
    }
    None
}

fn illustration(s: &mut Screen, book: &Book, opt: &Settings) -> Action {
    let rows = layout(s, book, opt, s.pos.chapter);
    let at = flow::line(&rows, s.pos);
    let end = at.saturating_add(s.rows(opt)).min(rows.len());
    for i in at..end {
        if let Some(index) = rows[i].image {
            if let Some(fig) = book.chapters[s.pos.chapter].images.get(index) {
                let label = if fig.alt.is_empty() {
                    fig.path.as_str()
                } else {
                    fig.alt.as_str()
                };
                s.message = format!("Illustration · {}", label);
                return Action::Illustration(index);
            }
        }
    }
    s.message = "No illustration on this page".to_string();
    Action::Continue
}

fn excerpt(book: &Book, pos: Position) -> String {
    let p = clamp(book, pos);
    let text = text_at(book, p);
    if text.is_empty() {
        if let Some(ch) = book.chapters.get(p.chapter) {
            for fig in &ch.images {
                if fig.block == p.block && !fig.alt.is_empty() {
                    return fig.alt.clone();
                }
            }
        }
    }
    let lo = match text[..p.byte].char_indices().rev().nth(18) {
        Some((i, _)) => i,
        None => 0,
    };
    let hi = match text[p.byte..].char_indices().nth(94) {
        Some((i, _)) => p.byte + i,
        None => text.len(),
    };
    let mut out = String::new();
    if lo > 0 {
        out.push('…');
    }
    out.push_str(&text[lo..hi]);
    if hi < text.len() {
        out.push('…');
    }
    out
}

fn chapter_title(book: &Book, p: Position) -> String {
    match book.chapters.get(p.chapter) {
        // Book metadata is untrusted. Never multiply an oversized title by
        // the number of Find matches or bookmarks on this chapter.
        Some(ch) if ch.title.len() > 1024 => {
            let title = ch.title.as_str();
            format!("{}…", &title[..title.floor_char_boundary(1024)])
        }
        Some(ch) => ch.title.clone(),
        None => String::new(),
    }
}

fn index(marks: &[Mark], p: Position) -> Option<usize> {
    for i in 0..marks.len() {
        if marks[i].pos == p {
            return Some(i);
        }
    }
    None
}

fn insert(marks: &mut Vec<Mark>, mark: Mark) {
    let mut i = marks.len();
    while i > 0 && before(mark.pos, marks[i - 1].pos) {
        i -= 1;
    }
    marks.insert(i, mark);
}

fn bookmark(s: &mut Screen, book: &Book, entry: &mut Entry) {
    let p = match &s.selection {
        Some(mark) => mark.pos,
        None => s.pos,
    };
    if let Some(i) = index(&entry.bookmarks, p) {
        entry.bookmarks.remove(i);
        s.message = "Bookmark removed".to_string();
    } else {
        insert(
            &mut entry.bookmarks,
            Mark {
                pos: p,
                text: excerpt(book, p),
                note: String::new(),
            },
        );
        s.message = "Bookmark saved".to_string();
    }
}

fn save_note(s: &mut Screen, entry: &mut Entry) {
    let Some(mut mark) = s.selection.take() else {
        return;
    };
    mark.note = s.query.clone();
    if let Some(i) = index(&entry.annotations, mark.pos) {
        entry.annotations.remove(i);
    }
    let empty = mark.note.is_empty();
    insert(&mut entry.annotations, mark);
    reset(s, Mode::Read);
    s.message = if empty { "Highlighted" } else { "Note saved" }.to_string();
}

fn annotate(s: &mut Screen, book: &Book, lib: &mut Library, idx: usize, edit: bool) {
    let Some(mark) = selection(s, book, &lib.settings) else {
        s.message = "Select a word or line".to_string();
        return;
    };
    let entry = &mut lib.entries[idx];
    let old = index(&entry.annotations, mark.pos);
    if !edit && old.is_some() {
        s.message = "Already highlighted · a edits the note".to_string();
        return;
    }
    // Hold the bytes of the original selection even if the terminal resizes.
    reset(s, Mode::Note);
    s.selection = Some(mark);
    if let Some(i) = old {
        s.query = entry.annotations[i].note.clone();
    }
    if !edit {
        save_note(s, entry);
    }
}

// Both Find and the filtered annotations list support n/N after Enter. Keep
// only anchors, independently of the overlay and of later page turns.
fn show_match(s: &mut Screen, book: &Book, entry: &Entry) {
    let Some(&anchor) = s.matches.get(s.match_idx) else {
        return;
    };
    go(s, book, anchor, true);
    let pos = s.pos;
    let text = &text_at(book, pos)[pos.byte..];
    let length = if s.last_find.is_empty() {
        let Some(i) = index(&entry.annotations, anchor) else {
            return;
        };
        text.floor_char_boundary(entry.annotations[i].text.len())
    } else {
        // find::search folds one scalar at a time. A matching character need
        // not have the same UTF-8 length in the book as in the query.
        match text.char_indices().nth(s.last_find.chars().count()) {
            Some((i, _)) => i,
            None => text.len(),
        }
    };
    if length > 0 {
        s.selection = Some(Mark {
            pos,
            text: text[..length].to_string(),
            note: String::new(),
        });
    }
    s.message = format!("Match {} of {}", s.match_idx + 1, s.matches.len());
}

fn find_again(s: &mut Screen, book: &Book, entry: &Entry, forward: bool) {
    let count = s.matches.len();
    if count == 0 {
        reset(s, Mode::Search);
        return;
    }
    s.match_idx = if forward {
        (s.match_idx + 1) % count
    } else if s.match_idx == 0 {
        count - 1
    } else {
        s.match_idx - 1
    };
    show_match(s, book, entry);
}

// The query of a filterable list starts with '/' while editing, so its
// commands can otherwise use single-letter keys. Prompt modes edit directly.
fn filterable(mode: Mode) -> bool {
    match mode {
        Mode::Shelf | Mode::Contents | Mode::Bookmarks | Mode::Annotations | Mode::Settings => true,
        _ => false,
    }
}

fn prompt(mode: Mode) -> bool {
    match mode {
        Mode::Note | Mode::Open | Mode::Search | Mode::AllSearch | Mode::Commands => true,
        _ => false,
    }
}

fn reset(s: &mut Screen, mode: Mode) {
    s.mode = mode;
    s.items.clear();
    s.query.clear();
    s.message.clear();
    s.confirm_hide.clear();
    s.selected = 0;
    s.from_shelf = false;
}

fn matches_filter(text: &str, note: &str, needle: &str) -> bool {
    needle.is_empty()
        || text.to_lowercase().contains(needle)
        || note.to_lowercase().contains(needle)
}

fn row(s: &mut Screen, q: &str, pos: Position, text: String, note: String) {
    if matches_filter(&text, &note, q) {
        s.items.push(Mark { pos, text, note });
    }
}

fn contents(s: &mut Screen, book: &Book, q: &str) {
    if !book.cover.is_empty() {
        row(s, q, start(0), "Cover".to_string(), "Artwork".to_string());
    }
    let first = s.items.len();
    if book.toc.is_empty() {
        for i in 0..book.chapters.len() {
            row(
                s,
                q,
                start(i),
                book.chapters[i].title.clone(),
                String::new(),
            );
        }
    } else {
        for (label, p) in &book.toc {
            row(s, q, *p, label.clone(), String::new());
        }
    }
    if s.query.is_empty() && first < s.items.len() {
        s.selected = first;
        for i in first..s.items.len() {
            if !before(s.pos, s.items[i].pos) {
                s.selected = i;
            }
        }
    }
}

fn marks_list(s: &mut Screen, book: &Book, marks: &[Mark], q: &str) {
    for m in marks {
        let mut text = excerpt(book, m.pos);
        if text.is_empty() {
            text = m.text.clone();
        }
        if text.is_empty() {
            text = "Illustration".to_string();
        }
        if m.note.is_empty() {
            row(s, q, m.pos, text, chapter_title(book, m.pos));
        } else {
            row(s, q, m.pos, m.note.clone(), text);
        }
    }
}

fn shelf_hint(s: &mut Screen) {
    let title = match s.collection {
        1 => "Continue",
        2 => "Recently added",
        3 => "Unread",
        4 => "Finished",
        _ => "All books",
    };
    let count = s.items.len();
    let unit = if count == 1 { "book" } else { "books" };
    s.message = format!(
        "{title} · {count} {unit} · Tab collections · / filter · i details · Del hide · r rescan · o open"
    );
}

fn shelf(s: &mut Screen, lib: &Library, idx: usize, book: &Book, q: &str) {
    let n = lib.entries.len();
    let here = percentage(s, book, &lib.settings);
    for j in 0..n {
        // The store retains insertion order. Prefer the current title on the
        // normal shelf; Recently added reverses insertion order instead.
        let i = if s.collection == 2 {
            n - 1 - j
        } else if j == 0 {
            idx
        } else if j <= idx {
            j - 1
        } else {
            j
        };
        let e = &lib.entries[i];
        if e.hidden || !matches_filter(&e.title, &e.author, q) {
            continue;
        }
        let percent = if i == idx { here } else { e.percent };
        if (s.collection == 1 && (percent == 0 || percent >= 100))
            || (s.collection == 3 && percent != 0)
            || (s.collection == 4 && percent < 100)
        {
            continue;
        }
        let author = if e.author.is_empty() {
            "Unknown author"
        } else {
            e.author.as_str()
        };
        let text = format!("{} · {}% · {}", e.title, percent, author);
        let pos = if i == idx { s.pos } else { e.pos };
        s.items.push(Mark {
            pos,
            text,
            note: e.path.clone(),
        });
    }
    shelf_hint(s);
}

fn theme(n: usize) -> &'static str {
    match n {
        1 => "Parchment",
        2 => "Midnight",
        _ => "Omarchy",
    }
}

// Settings have no document location. Use pos.block as the stable, unfiltered
// row id; a search must not change which preference or folder is edited.
fn setting(s: &mut Screen, q: &str, id: usize, label: &str, value: String) {
    let pos = Position {
        chapter: 0,
        block: id,
        byte: 0,
    };
    row(s, q, pos, label.to_string(), value);
}

fn settings(s: &mut Screen, lib: &Library, q: &str) {
    let opt = &lib.settings;
    setting(s, q, 0, "Text width", format!("{} columns", opt.width));
    setting(s, q, 1, "Side margins", format!("{} columns", opt.margin));
    setting(s, q, 2, "Paragraph gap", format!("{} blank lines", opt.gap));
    setting(
        s,
        q,
        3,
        "First line indent",
        format!("{} columns", opt.indent),
    );
    setting(
        s,
        q,
        4,
        "Line spacing",
        format!("{}×", opt.spacing.saturating_add(1)),
    );
    setting(s, q, 5, "Palette", theme(opt.theme).to_string());
    let focus = if opt.focus { "On" } else { "Off" };
    setting(s, q, 6, "Focus mode", focus.to_string());
    for i in 0..lib.watched.len() {
        setting(s, q, 7 + i, "Watching", lib.watched[i].clone());
    }
    setting(
        s,
        q,
        7 + lib.watched.len(),
        "Restore defaults",
        "Retain books and folders".to_string(),
    );
}

fn cycle(value: usize, lo: usize, hi: usize, step: usize, forward: bool) -> usize {
    if forward {
        if value > hi - step { lo } else { value + step }
    } else if value < lo + step {
        hi
    } else {
        value - step
    }
}

fn change(s: &mut Screen, lib: &mut Library, forward: bool) {
    let Some(item) = s.items.get(s.selected) else {
        return;
    };
    let opt = &mut lib.settings;
    match item.pos.block {
        0 => opt.width = cycle(opt.width, 32, 110, 2, forward),
        1 => opt.margin = cycle(opt.margin, 0, 10, 1, forward),
        2 => opt.gap = cycle(opt.gap, 0, 3, 1, forward),
        3 => opt.indent = cycle(opt.indent, 0, 8, 1, forward),
        4 => opt.spacing = cycle(opt.spacing, 0, 1, 1, forward),
        5 => opt.theme = cycle(opt.theme, 0, 2, 1, forward),
        6 => opt.focus = !opt.focus,
        id => {
            if id == 7 + lib.watched.len() {
                *opt = Settings::default();
            } else {
                s.message = "Delete stops watching this folder".to_string();
            }
        }
    }
}

fn commands(s: &mut Screen) {
    let actions = [
        ("Toggle bookmark here", "b"),
        ("Highlight", "h"),
        ("Add or edit note", "a"),
        ("Bookmarks", "m"),
        ("Highlights and notes", "H"),
        ("Table of contents", "c"),
        ("Focus mode", "f"),
        ("Find in book", "/"),
        ("Bookshelf", "l"),
        ("Search all books", "s"),
        ("Open book", "o"),
        ("Reading settings", ","),
        ("Keyboard shortcuts", "?"),
        ("Cover", "v"),
        ("View illustration", "i"),
        ("Next match", "n"),
        ("Previous match", "N"),
        ("Back after jump", "Backspace"),
        ("Previous section", "["),
        ("Next section", "]"),
        ("Cycle palette", "Ctrl+T"),
        ("Widen text", "+"),
        ("Narrow text", "-"),
        ("Quit", "q"),
    ];
    let query = s.query.to_lowercase();
    for (label, shortcut) in actions {
        let haystack = format!("{} {}", label, shortcut).to_lowercase();
        let mut found = true;
        for word in query.split_whitespace() {
            if !haystack.contains(word) {
                found = false;
                break;
            }
        }
        if found {
            s.items.push(Mark {
                pos: s.pos,
                text: label.to_string(),
                note: shortcut.to_string(),
            });
        }
    }
}

pub fn refresh(s: &mut Screen, lib: &Library, idx: usize, book: &Book) {
    s.items.clear();
    let q = s.query.strip_prefix('/').unwrap_or("").to_lowercase();
    match s.mode {
        Mode::Contents => contents(s, book, &q),
        Mode::Bookmarks => marks_list(s, book, &lib.entries[idx].bookmarks, &q),
        Mode::Annotations => marks_list(s, book, &lib.entries[idx].annotations, &q),
        Mode::Shelf => shelf(s, lib, idx, book, &q),
        Mode::Settings => settings(s, lib, &q),
        Mode::Commands => commands(s),
        Mode::Search => {
            if !s.query.trim().is_empty() {
                s.items = find::search(book, s.query.trim(), 500);
                for item in &mut s.items {
                    item.note = chapter_title(book, item.pos);
                }
            }
        }
        _ => {}
    }
    s.selected = s.selected.min(s.items.len().saturating_sub(1));
}

fn open(s: &mut Screen, lib: &Library, idx: usize, book: &Book, mode: Mode) {
    let shelf = s.mode == Mode::Shelf || s.from_shelf;
    reset(s, mode);
    if mode == Mode::Shelf && !shelf {
        s.collection = 0;
    }
    s.from_shelf = shelf && mode != Mode::Shelf;
    refresh(s, lib, idx, book);
}

fn dismiss(s: &mut Screen, lib: &Library, idx: usize, book: &Book) {
    if filterable(s.mode) && !s.query.is_empty() {
        s.query.clear();
        s.selected = 0;
        refresh(s, lib, idx, book);
    } else if s.from_shelf {
        open(s, lib, idx, book, Mode::Shelf);
    } else {
        reset(s, Mode::Read);
    }
}

fn palette(s: &mut Screen, lib: &mut Library, idx: usize, book: &Book) {
    let n = cycle(lib.settings.theme, 0, 2, 1, true);
    lib.settings.theme = n;
    if s.mode == Mode::Settings {
        refresh(s, lib, idx, book);
    }
    s.message = theme(n).to_string();
}

fn read(s: &mut Screen, lib: &mut Library, idx: usize, book: &Book, k: &str) -> Action {
    match k {
        "q" => return Action::Quit,
        " " | "PgDn" | "Right" => turn(s, book, &lib.settings, true, true),
        "Left" | "PgUp" => turn(s, book, &lib.settings, false, true),
        "j" | "Down" => turn(s, book, &lib.settings, true, false),
        "k" | "Up" => turn(s, book, &lib.settings, false, false),
        "[" | "]" | "g" | "Home" => {
            let chapter = match k {
                "[" => s.pos.chapter.saturating_sub(1),
                "]" => (s.pos.chapter + 1).min(book.chapters.len().saturating_sub(1)),
                _ => s.pos.chapter,
            };
            go(s, book, start(chapter), true);
        }
        "G" | "End" => {
            let rows = layout(s, book, &lib.settings, s.pos.chapter);
            if let Some(p) = previous(&rows, rows.len(), s.rows(&lib.settings), true) {
                go(s, book, p, true);
            }
        }
        "Backspace" => {
            if let Some(p) = s.history.pop() {
                go(s, book, p, false);
            }
        }
        "Esc" => s.selection = None,
        "b" => bookmark(s, book, &mut lib.entries[idx]),
        "h" | "a" => annotate(s, book, lib, idx, k == "a"),
        "n" | "N" => find_again(s, book, &lib.entries[idx], k == "n"),
        "v" => return Action::Cover,
        "i" => return illustration(s, book, &lib.settings),
        "f" => lib.settings.focus = !lib.settings.focus,
        "Ctrl+T" => palette(s, lib, idx, book),
        "-" | "−" | "+" | "=" => {
            let width = lib.settings.width;
            let new_width = if k == "-" || k == "−" {
                width.saturating_sub(4)
            } else {
                width.saturating_add(4)
            };
            lib.settings.width = new_width.clamp(32, 110);
            s.message = format!("Reading width · {} columns", lib.settings.width);
        }
        "m" => open(s, lib, idx, book, Mode::Bookmarks),
        "H" => open(s, lib, idx, book, Mode::Annotations),
        "c" => open(s, lib, idx, book, Mode::Contents),
        "l" => open(s, lib, idx, book, Mode::Shelf),
        "/" | "Ctrl+F" => open(s, lib, idx, book, Mode::Search),
        "s" => open(s, lib, idx, book, Mode::AllSearch),
        "o" => return Action::Browse(String::new()),
        "Ctrl+L" => open(s, lib, idx, book, Mode::Open),
        "," => open(s, lib, idx, book, Mode::Settings),
        "?" | "F1" => open(s, lib, idx, book, Mode::Help),
        _ => {}
    }
    Action::Continue
}

fn activate(s: &mut Screen, lib: &mut Library, idx: usize, book: &Book) -> Action {
    if s.mode == Mode::Note {
        save_note(s, &mut lib.entries[idx]);
        return Action::Continue;
    }
    if s.mode == Mode::Open {
        let path = s.query.trim().to_string();
        if path.is_empty() {
            s.message = "Enter a book path".to_string();
            return Action::Continue;
        }
        return Action::Open(path);
    }
    let Some(item) = s.items.get(s.selected) else {
        return Action::Continue;
    };
    let pos = item.pos;
    let note = item.note.clone();
    match s.mode {
        Mode::Settings => {
            change(s, lib, true);
            refresh(s, lib, idx, book);
        }
        Mode::Commands => {
            reset(s, Mode::Read);
            return read(s, lib, idx, book, &note);
        }
        Mode::Contents | Mode::Bookmarks => {
            let cover = s.mode == Mode::Contents && !note.is_empty();
            reset(s, Mode::Read);
            if cover {
                return Action::Cover;
            }
            go(s, book, pos, true);
        }
        Mode::Search | Mode::Annotations => {
            s.matches.clear();
            for m in &s.items {
                s.matches.push(m.pos);
            }
            s.match_idx = s.selected;
            s.last_find.clear();
            if s.mode == Mode::Search {
                s.last_find = s.query.trim().to_string();
            }
            reset(s, Mode::Read);
            show_match(s, book, &lib.entries[idx]);
        }
        Mode::Browse => return Action::Open(note),
        Mode::Shelf | Mode::AllSearch => {
            let jump = s.mode == Mode::AllSearch;
            reset(s, Mode::Read);
            if jump {
                return Action::Jump(note, pos);
            }
            return Action::Open(note);
        }
        _ => {}
    }
    Action::Continue
}

fn delete(s: &mut Screen, lib: &mut Library, idx: usize, book: &Book) {
    let Some(item) = s.items.get(s.selected) else {
        return;
    };
    let p = item.pos;
    match s.mode {
        Mode::Shelf => {
            s.confirm_hide = item.note.clone();
            s.message = "Enter to hide · Esc cancel · Files and notes kept".to_string();
            return;
        }
        Mode::Bookmarks => {
            let marks = &mut lib.entries[idx].bookmarks;
            if let Some(i) = index(marks, p) {
                marks.remove(i);
            }
        }
        Mode::Annotations => {
            let marks = &mut lib.entries[idx].annotations;
            if let Some(i) = index(marks, p) {
                marks.remove(i);
            }
            if s.last_find.is_empty() {
                s.matches.clear();
                s.match_idx = 0;
            }
            s.selection = None;
        }
        Mode::Settings => {
            if p.block >= 7 && p.block - 7 < lib.watched.len() {
                lib.watched.remove(p.block - 7);
                s.message = "Stopped watching folder".to_string();
            }
        }
        _ => return,
    }
    refresh(s, lib, idx, book);
}

fn confirm_hide(s: &mut Screen, lib: &mut Library, idx: usize, book: &Book, yes: bool) {
    // Re-check the exact path, never just an index into a filtered shelf.
    let mut hidden = false;
    if yes && s.selected < s.items.len() && s.items[s.selected].note == s.confirm_hide {
        for e in &mut lib.entries {
            if !e.hidden && e.path == s.confirm_hide {
                e.hidden = true;
                hidden = true;
                break;
            }
        }
    }
    s.confirm_hide.clear();
    refresh(s, lib, idx, book);
    if hidden {
        s.message = "Removed from shelf · files and notes kept".to_string();
    }
}

fn edited(s: &mut Screen, lib: &Library, idx: usize, book: &Book) -> Action {
    s.selected = 0;
    refresh(s, lib, idx, book);
    if s.mode == Mode::AllSearch && !s.query.trim().is_empty() {
        return Action::AllSearch(s.query.trim().to_string());
    }
    Action::Continue
}

// Pasted data must never dispatch a command, even when the whole string is
// exactly the name of a key. Validate the entire edit, then search only once.
pub fn paste(s: &mut Screen, lib: &mut Library, idx: usize, book: &Book, text: &str) -> Action {
    if s.mode == Mode::Browse {
        open(s, lib, idx, book, Mode::Open);
    }
    let filter = filterable(s.mode) && !s.query.is_empty();
    if text.is_empty() || (!prompt(s.mode) && !filter) || !s.confirm_hide.is_empty() {
        return Action::Continue;
    }
    let limit = match s.mode {
        Mode::Commands => 128,
        Mode::Open => 4096,
        _ => 2048,
    };
    if s.query.len().saturating_add(text.len()) > limit {
        s.message = "Input too long".to_string();
        return Action::Continue;
    }
    for c in text.chars() {
        if c.is_control() {
            return Action::Continue;
        }
    }
    s.message.clear();
    s.query.push_str(text);
    edited(s, lib, idx, book)
}

fn edit(s: &mut Screen, lib: &mut Library, idx: usize, book: &Book, k: &str) -> Action {
    let filter = filterable(s.mode);
    match k {
        "Backspace" => {
            if !filter || s.query.len() > 1 {
                s.query.pop();
            }
        }
        "Ctrl+U" => {
            s.query.clear();
            if filter {
                s.query.push('/');
            }
        }
        _ => {
            if k.starts_with("Ctrl+") {
                return Action::Continue;
            }
            return paste(s, lib, idx, book, k);
        }
    }
    edited(s, lib, idx, book)
}

fn move_cursor(s: &mut Screen, k: &str) {
    // Help is the UI's static list, not a copy in Screen.items.
    let last = if s.mode == Mode::Help {
        19
    } else {
        s.items.len().saturating_sub(1)
    };
    // Mirror the renderer's centered panel and one/two-line entry stride.
    let h = if s.height >= 22 {
        (s.height - 4).min(33)
    } else {
        s.height
    };
    let rows = h.saturating_sub(if h >= 10 { 7 } else { 4 });
    let stride = match s.mode {
        Mode::Commands | Mode::Settings | Mode::Contents | Mode::Help | Mode::Browse => 1,
        _ if rows >= 6 => 2,
        _ => 1,
    };
    let page = (rows / stride).max(1);
    s.selected = match k {
        "Up" | "k" => s.selected.saturating_sub(1),
        "Down" | "j" => s.selected.saturating_add(1).min(last),
        "Home" | "g" => 0,
        "End" | "G" => last,
        "PgUp" => s.selected.saturating_sub(page),
        "PgDn" => s.selected.saturating_add(page).min(last),
        _ => s.selected,
    };
}

fn overlay(s: &mut Screen, lib: &mut Library, idx: usize, book: &Book, k: &str) -> Action {
    let editing = prompt(s.mode) || !s.query.is_empty();
    if s.mode == Mode::Shelf {
        shelf_hint(s);
    }
    match k {
        "Esc" => dismiss(s, lib, idx, book),
        "Enter" => return activate(s, lib, idx, book),
        "Delete" => delete(s, lib, idx, book),
        "Up" | "Down" | "PgUp" | "PgDn" | "Home" | "End" => move_cursor(s, k),
        "Left" | "Right" => {
            if s.mode == Mode::Settings {
                change(s, lib, k == "Right");
                refresh(s, lib, idx, book);
            }
        }
        "Tab" | "BackTab" => {
            if s.mode == Mode::Shelf {
                s.collection = cycle(s.collection, 0, 4, 1, k == "Tab");
                s.selected = 0;
                refresh(s, lib, idx, book);
            }
        }
        "Ctrl+L" if s.mode == Mode::Open => s.query.clear(),
        "F1" | "?" if s.mode == Mode::Help => dismiss(s, lib, idx, book),
        "F1" if !editing => open(s, lib, idx, book, Mode::Help),
        "/" | "." | "~" if s.mode == Mode::Browse => return paste(s, lib, idx, book, k),
        _ if editing => return edit(s, lib, idx, book, k),
        "/" | "Ctrl+F" if filterable(s.mode) => s.query.push('/'),
        "j" | "k" | "g" | "G" => move_cursor(s, k),
        "q" => return Action::Quit,
        "?" => open(s, lib, idx, book, Mode::Help),
        "," => open(s, lib, idx, book, Mode::Settings),
        "s" => open(s, lib, idx, book, Mode::AllSearch),
        "o" if s.mode == Mode::Shelf => return Action::Browse(String::new()),
        "r" if s.mode == Mode::Shelf => return Action::Rescan,
        "Ctrl+L" if s.mode == Mode::Shelf || s.mode == Mode::Browse => {
            open(s, lib, idx, book, Mode::Open);
        }
        "w" if s.mode == Mode::Browse => return Action::Watch,
        "Backspace" if s.mode == Mode::Browse => {
            if let Some(item) = s.items.first() {
                if item.text == "../" {
                    return Action::Browse(item.note.clone());
                }
            }
        }
        "i" if s.mode == Mode::Shelf => {
            if let Some(item) = s.items.get(s.selected) {
                for e in &lib.entries {
                    if e.path == item.note {
                        s.message = format!(
                            "{} bookmarks · {} annotations · {}",
                            e.bookmarks.len(),
                            e.annotations.len(),
                            e.path
                        );
                        break;
                    }
                }
            }
        }
        _ => {}
    }
    Action::Continue
}

pub fn key(s: &mut Screen, lib: &mut Library, idx: usize, book: &Book, key: &str) -> Action {
    if key == "Ctrl+C" || key == "Ctrl+Q" {
        return Action::Quit;
    }
    s.message.clear();
    s.pos = clamp(book, s.pos);
    if s.mode == Mode::Shelf && !s.confirm_hide.is_empty() {
        confirm_hide(s, lib, idx, book, key == "Enter");
    } else if key == "Ctrl+K" {
        if s.mode == Mode::Commands {
            dismiss(s, lib, idx, book);
        } else if s.mode != Mode::Note {
            open(s, lib, idx, book, Mode::Commands);
        }
    } else if key == "Ctrl+T" {
        palette(s, lib, idx, book);
    } else if s.mode == Mode::Read {
        return read(s, lib, idx, book, key);
    } else {
        return overlay(s, lib, idx, book, key);
    }
    Action::Continue
}
