use super::{Frame, Ink, Line, Paper, safe, window};
use crate::flow;
use crate::model::{Book, Library, Mark, Mode, Screen};

fn title(mode: Mode) -> &'static str {
    match mode {
        Mode::Help => "Keyboard shortcuts",
        Mode::Contents => "Contents",
        Mode::Search => "Find in book",
        Mode::Shelf => "Bookshelf",
        Mode::Bookmarks => "Bookmarks",
        Mode::Annotations => "Highlights and notes",
        Mode::Note => "Edit note",
        Mode::Open | Mode::Browse => "Open a book",
        Mode::Settings => "Reading settings",
        Mode::Commands => "Commands",
        Mode::AllSearch => "Search all books",
        _ => "Leafline",
    }
}

fn hint(mode: Mode) -> &'static str {
    match mode {
        Mode::Help => "↑ ↓  Scroll   Esc  Back",
        Mode::Shelf => "Enter  Read   Tab  Collection   i  Details   Del  Remove",
        Mode::Bookmarks | Mode::Annotations => "Enter  Jump   Del  Remove",
        Mode::Settings => "← →  Adjust   Del  Unwatch folder",
        Mode::Open => "Enter  Open path   Esc  Cancel",
        Mode::Browse => "Enter Open · Backspace Up · w Watch folder · Ctrl+L Enter path",
        Mode::Commands => "Enter  Run   ↑ ↓  Choose",
        Mode::Note => "Enter  Save   Esc  Cancel",
        _ => "Enter  Jump   ↑ ↓  Choose",
    }
}

fn empty(s: &Screen) -> &'static str {
    if !s.query.is_empty() {
        return "No matches.";
    }
    match s.mode {
        Mode::Bookmarks => "Press b while reading to save a bookmark.",
        Mode::Annotations => "Press h to highlight a line or a to add a note.",
        Mode::Search => "Type a word or phrase to search this book.",
        Mode::AllSearch => "Type to search the text of every book.",
        Mode::Shelf => "No books in this collection.",
        Mode::Contents => "No contents available.",
        _ => "No matches.",
    }
}

// Clip the *beginning* of long paths and edits so the filename or insertion
// point remains visible. Walk valid UTF-8 boundaries, measuring in cells.
fn tail(text: &str, width: usize) -> String {
    let clean = safe(text);
    let v = clean.as_str();
    if flow::cells(v) <= width {
        return clean;
    }
    let mut n = 1;
    let mut start = v.len();
    for (i, c) in v.char_indices().rev() {
        n += flow::cells(&v[i..i + c.len_utf8()]);
        if n > width {
            break;
        }
        start = i;
    }
    format!("…{}", &v[start..])
}

fn field(f: &mut Frame, line: Line, prompt: &str, query: &str) {
    f.label(line, Ink::Key, prompt);
    let input = line.skip(flow::cells(prompt));
    let mut visible = tail(query, input.width.saturating_sub(1));
    visible.push('▏');
    f.label(input, Ink::Body, &visible);
}

fn context(f: &mut Frame, line: Line, s: &Screen, book: &Book) {
    match s.mode {
        Mode::Search | Mode::AllSearch => field(f, line, "Find  ›  ", &s.query),
        Mode::Commands => field(f, line, "Run  ›  ", &s.query),
        Mode::Open => field(f, line, "Path  ›  ", &s.query),
        Mode::Browse => f.label(line, Ink::Key, &tail(&s.folder, line.width)),
        Mode::Note => {
            let quote = if let Some(m) = &s.selection {
                m.text.as_str()
            } else {
                ""
            };
            f.label(line, Ink::Muted, "▌");
            f.label(line.skip(2), Ink::Muted, quote);
        }
        Mode::Help => f.label(line, Ink::Muted, "Reading and navigation"),
        _ => {
            if let Some(query) = s.query.strip_prefix('/') {
                field(f, line, "Filter  ›  ", query);
            } else {
                let left = f.badge(line, Ink::Key, "/  Filter", 4);
                let info = match s.mode {
                    Mode::Shelf => match s.collection {
                        1 => "Continue",
                        2 => "Recently added",
                        3 => "Unread",
                        4 => "Finished",
                        _ => "All books",
                    },
                    Mode::Settings => "Use ← and → to adjust",
                    _ => book.title.as_str(),
                };
                f.label(left, Ink::Muted, info);
            }
        }
    }
}

// A note edits the exact selection quoted above. Preserve spaces, keep the
// cursor on the last visible line, and never change the direction of clipping
// just because the user resized the terminal while editing.
fn editor(f: &mut Frame, line: Line, height: usize, query: &str) {
    let mut input = safe(query);
    input.push('▏');
    let v = input.as_str();
    let mut starts = vec![0usize];
    let mut used = 0;
    for (i, c) in v.char_indices() {
        let cells = flow::cells(&v[i..i + c.len_utf8()]);
        if used + cells > line.width {
            starts.push(i);
            used = 0;
        }
        used += cells;
    }
    let first = starts.len().saturating_sub(height);
    starts.push(v.len());
    for i in first..starts.len() - 1 {
        let row = Line {
            y: line.y + i - first,
            ..line
        };
        f.label(row, Ink::Body, &v[starts[i]..starts[i + 1]]);
    }
}

fn help(f: &mut Frame, area: Line, height: usize, selected: usize) {
    // Control scrolls through 0..=19 without constructing Screen.items.
    let keys = [
        ("Space  →  PgDn", "Next page"),
        ("←  PgUp", "Previous page"),
        ("j k  or  ↓ ↑", "Scroll one line"),
        ("[  ]", "Previous or next section"),
        ("g  G", "Start or end of this section"),
        ("c  v  i", "Contents, cover, illustration preview"),
        ("/  or  Ctrl+F", "Find text in this book"),
        ("n  N", "Next or previous match"),
        ("Backspace", "Return after a jump"),
        ("b  m", "Toggle a bookmark or browse bookmarks"),
        ("h  a  H", "Highlight, edit a note, view notes"),
        ("l  o  s", "Bookshelf, browse files, search all books"),
        ("Tab  Shift+Tab", "Switch shelf collection"),
        ("i  Delete", "Book details or remove from shelf"),
        (",  −  +", "Settings, narrow or widen text"),
        ("f  Ctrl+T", "Toggle focus or cycle palettes"),
        ("Ctrl+K", "Search commands"),
        ("/  Delete", "Filter list or remove a mark"),
        ("Enter  Esc", "Choose or return"),
        ("?  q", "Show shortcuts or quit"),
    ];
    let first = window(selected, keys.len(), height);
    let split = (area.width / 3).min(18);
    for i in first..(first + height).min(keys.len()) {
        let mut row = Line {
            y: area.y + i - first,
            ..area
        };
        if i == selected && height < keys.len() {
            row.paper = Paper::Selection;
            f.fill(row);
        }
        f.label(row.take(split), Ink::Key, keys[i].0);
        f.label(row.skip(split + 1), Ink::Body, keys[i].1);
    }
}

fn detail<'a>(mode: Mode, item: &'a Mark, book: &'a Book) -> &'a str {
    if mode == Mode::Browse {
        return "";
    }
    if !item.note.is_empty() {
        return item.note.as_str();
    }
    if mode == Mode::Bookmarks || mode == Mode::Annotations || mode == Mode::Search {
        if let Some(chapter) = book.chapters.get(item.pos.chapter) {
            return chapter.title.as_str();
        }
    }
    ""
}

fn entries(f: &mut Frame, area: Line, height: usize, s: &Screen, book: &Book, lib: &Library) {
    if s.items.is_empty() {
        f.label(area, Ink::Muted, empty(s));
        return;
    }
    let dense = matches!(s.mode, Mode::Commands | Mode::Settings | Mode::Contents | Mode::Browse);
    let stride = if !dense && height >= 6 { 2 } else { 1 };
    let count = height / stride;
    let selected = s.selected.min(s.items.len() - 1);
    let first = window(selected, s.items.len(), count);
    for i in first..(first + count).min(s.items.len()) {
        let item = &s.items[i];
        let mut row = Line {
            y: area.y + (i - first) * stride,
            ..area
        };
        let mut ink = Ink::Body;
        if i == selected {
            row.paper = Paper::Selection;
            for dy in 0..stride {
                f.fill(Line {
                    y: row.y + dy,
                    ..row
                });
            }
            f.label(row, Ink::Key, "▌");
            ink = Ink::Title;
        }
        let text = row.skip(2);
        let secondary = detail(s.mode, item, book);
        if stride == 2 {
            f.label(text, ink, &item.text);
            let second = Line {
                y: text.y + 1,
                ..text
            };
            if s.mode == Mode::AllSearch {
                // Keep the full result line for the passage. A long book
                // title must not push the matching text off the screen.
                let mut title = "";
                for entry in &lib.entries {
                    if entry.path == item.note && !entry.hidden {
                        title = entry.title.as_str();
                        break;
                    }
                }
                let path = tail(secondary, text.width / 2);
                let room = f.badge(second, Ink::Muted, &path, 10);
                f.label(room, Ink::Muted, title);
            } else if s.mode == Mode::Shelf {
                f.label(second, Ink::Muted, &tail(secondary, text.width));
            } else {
                f.label(second, Ink::Muted, secondary);
            }
        } else if !secondary.is_empty() && (dense || text.width >= 38) {
            let width = flow::cells(secondary).min(text.width / 2);
            let cut = text.width - width;
            f.label(text.take(cut.saturating_sub(2)), ink, &item.text);
            let tone = if s.mode == Mode::Commands {
                Ink::Key
            } else {
                Ink::Muted
            };
            f.label(text.skip(cut), tone, secondary);
        } else {
            f.label(text, ink, &item.text);
        }
    }
}

pub(super) fn draw(f: &mut Frame, s: &Screen, book: &Book, lib: &Library) {
    let width = if s.width >= 88 {
        (s.width - 8).min(83)
    } else {
        s.width
    };
    let limit = match s.mode {
        Mode::Open => 10,
        Mode::Note => 15,
        Mode::Help => 27,
        _ => 33,
    };
    let available = if s.height >= 22 {
        s.height - 4
    } else {
        s.height
    };
    let height = available.min(limit);
    let top = (s.height - height) / 2;
    let panel = Line {
        x: (s.width - width) / 2,
        y: top,
        width,
        paper: Paper::Panel,
    };
    for dy in 0..height {
        f.fill(Line {
            y: top + dy,
            ..panel
        });
    }
    let pad = if height >= 10 { 1 } else { 0 };
    if pad != 0 {
        f.label(panel, Ink::Key, &"─".repeat(width));
    }
    let inner = panel.inset(if width >= 46 { 3 } else { 1 });
    let head = Line {
        y: top + pad,
        ..inner
    };
    let left = f.badge(head, Ink::Key, "Esc ×", 6);
    let mut heading = left;
    if !s.items.is_empty() && s.mode != Mode::Open && s.mode != Mode::Note && s.mode != Mode::Help {
        let count = s.items.len();
        let index = s.selected.min(count - 1) + 1;
        let label = format!("{} / {}", index, count);
        heading = f.badge(left, Ink::Muted, &label, flow::cells(title(s.mode)));
    }
    f.label(heading, Ink::Title, title(s.mode));
    let sub = Line {
        y: head.y + pad + 1,
        ..inner
    };
    context(f, sub, s, book);
    f.rule(Line {
        y: sub.y + 1,
        ..inner
    });
    let area = Line {
        y: sub.y + 2,
        ..inner
    };
    let foot = Line {
        y: top + height - 1 - pad,
        ..inner
    };
    let rows = foot.y - area.y;
    match s.mode {
        Mode::Help => help(f, area, rows, s.selected),
        Mode::Open => f.label(
            area,
            Ink::Muted,
            "Type a local EPUB or TXT path, including spaces.",
        ),
        Mode::Note => editor(f, area, rows, &s.query),
        _ => entries(f, area, rows, s, book, lib),
    }
    if !s.message.is_empty() {
        f.label(foot, Ink::Key, &s.message);
    } else {
        f.label(foot, Ink::Key, hint(s.mode));
    }
}
