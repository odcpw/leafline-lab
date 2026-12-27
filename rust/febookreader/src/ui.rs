use crate::app::Reader;
use crate::panel::Target;
use crate::panel::{Kind, Panel};
use f_suite_ui::terminal::layout::Rect;
use f_suite_ui::terminal::render::cell::Cell;
use f_suite_ui::terminal::text::{Line, Span, Text};
use f_suite_ui::terminal::widgets::paragraph::Paragraph;
use f_suite_ui::terminal::{Frame, KeyCode as K, PackedRgba as C, Style, Widget};
use unicode_width::UnicodeWidthStr;

#[derive(Default, Clone, Copy)]
pub struct Geometry {
    pub body: Rect,
    pub list_rows: usize,
}
#[derive(Clone, Copy)]
pub enum Hit {
    Key(K),
    Toc(usize),
    Image(usize),
    Item(usize),
}
fn area(x: u16, y: u16, w: u16, h: u16) -> Rect {
    Rect::new(x, y, w, h)
}
fn paint(f: &mut Frame, r: Rect, c: C) {
    f.buffer.fill(r, Cell::from_char(' ').with_bg(c));
}
fn text(f: &mut Frame, x: u16, y: u16, w: u16, s: &str, st: Style) {
    if w > 0 && y < f.height() {
        Paragraph::new(s).style(st).render(area(x, y, w, 1), f);
    }
}
fn width(s: &str) -> u16 {
    UnicodeWidthStr::width(s).min(u16::MAX as usize) as u16
}
fn clipped(s: &str, w: u16) -> String {
    f_suite_ui::clipped(s, w as usize)
}
fn rule(f: &mut Frame, x: u16, y: u16, w: u16, c: C) {
    text(f, x, y, w, &"─".repeat(w as usize), Style::new().fg(c));
}
fn hit(a: &Reader, r: Rect, h: Hit) {
    a.hits.borrow_mut().push((r, h));
}
fn button(a: &Reader, f: &mut Frame, x: u16, y: u16, max: u16, caption: &str, key: K) -> u16 {
    let n = width(caption);
    if x.saturating_add(n) > max {
        return x;
    }
    text(f, x, y, n, caption, a.palette.key());
    hit(a, area(x, y, n, 1), Hit::Key(key));
    x + n + 3
}
fn section(title: &str) -> (&str, &str) {
    if let Some((num, name)) = title.split_once(": ")
        && !num.is_empty()
        && num
            .chars()
            .all(|c| c.is_ascii_digit() || "IVXLCDM".contains(c))
    {
        (num, name)
    } else {
        ("", title)
    }
}
pub fn draw(a: &Reader, f: &mut Frame) {
    let (w, h) = (f.width(), f.height());
    let t = a.palette;
    a.hits.borrow_mut().clear();
    paint(f, f.area(), t.bg);
    if w < 24 || h < 8 {
        text(f, 0, 0, w, "Leafline", t.key());
        text(f, 0, 2, w, "Enlarge this tile", t.text());
        return;
    }
    let sidebar = if !a.focus && w >= 98 && h >= 19 {
        (w / 4).clamp(26, 35)
    } else {
        0
    };
    let pad = if w < 45 { 1 } else { 3 };
    let top = if a.focus {
        0
    } else if h >= 17 {
        3
    } else {
        1
    };
    let available = w - sidebar;
    let col = (a.width as u16)
        .min(available.saturating_sub(2 * (a.margin as u16).min(available.saturating_sub(22) / 2)))
        .max(2);
    let left = sidebar + (available - col) / 2;
    let running_y = if h >= 21 { top + 1 } else { top };
    let title_y = running_y + 1;
    let tall = h >= 21;
    let start = title_y + if tall { 3 } else { 2 };
    let status_y = h - 2;
    let body = area(left, start, col, status_y.saturating_sub(start).max(1));
    a.geometry.set(Geometry { body, list_rows: 0 });
    a.ensure_flow(col as usize);
    if let Some(panel) = &a.panel {
        draw_panel(a, f, panel);
        return;
    }
    if !a.focus {
        paint(f, area(0, 0, w, top), t.panel);
        let y = if top == 3 { 1 } else { 0 };
        text(f, pad, y, 13, "▥  LEAFLINE", t.key());
        let x = if w >= 66 {
            button(a, f, 19, y, w - 2, "l  Bookshelf", K::Char('l'))
        } else {
            16
        };
        if w >= 72 {
            button(a, f, x, y, w - 2, "o  Open book", K::Char('o'));
        }
        if w < 66 {
            button(a, f, x, y, w - 2, "l  Shelf", K::Char('l'));
        }
        let label = if w >= 45 { "?  Keys" } else { "?" };
        button(a, f, w - width(label) - pad, y, w, label, K::Char('?'));
    }
    if sidebar > 0 {
        draw_sidebar(a, f, sidebar, top, h);
    }
    let ch = &a.book.chapters[a.pos.chapter];
    let (num, title) = section(&ch.title);
    let label = if num.is_empty() {
        format!("SECTION {} / {}", a.pos.chapter + 1, a.book.chapters.len())
    } else {
        format!("CHAPTER {num}")
    };
    text(f, left, running_y, col, &label, t.key());
    if sidebar == 0 {
        let avail = col.saturating_sub(width(&label) + 3);
        let book = clipped(&a.book.title, avail);
        if avail >= 10 {
            text(
                f,
                left + col - width(&book),
                running_y,
                width(&book),
                &book,
                t.dim(),
            );
        }
    }
    text(f, left, title_y, col, &clipped(title, col), t.text().bold());
    if tall {
        rule(f, left, title_y + 1, col, t.rule);
    }
    let flow = a.flow.borrow();
    let start_line = flow.line(a.pos);
    let mut artwork = a.illustrations.borrow_mut();
    let visible: Vec<_> = flow
        .visible(start_line)
        .filter_map(|(_, row)| row.image)
        .collect();
    artwork.retain(|i, _| visible.contains(i));
    let mut has_picture = false;
    for (i, r) in flow.visible(start_line) {
        if let Some(index) = r.image {
            let bounds = area(left, start + i as u16, col, r.height as u16);
            let fig = &ch.images[index];
            let native = crate::cover::Cover::inline_supported();
            let drawn = native
                && artwork
                    .entry(index)
                    .or_insert_with(|| a.book.illustration(a.pos.chapter, index))
                    .as_ref()
                    .is_some_and(|art| art.draw(f, bounds, true, t.bg));
            if !drawn {
                let caption = fig.description(ch);
                let label = if native {
                    format!("{caption} · image unavailable")
                } else {
                    format!("i  {caption}")
                };
                text(
                    f,
                    left,
                    bounds.y,
                    col,
                    &clipped(&label, col),
                    t.dim().italic(),
                );
            }
            if drawn || !native {
                has_picture = true;
                hit(a, bounds, Hit::Image(index));
            }
            continue;
        }
        if r.gap() {
            continue;
        }
        let b = &ch.blocks[r.block];
        let mut cuts = vec![r.bytes.start, r.bytes.end];
        let active = a
            .highlight
            .filter(|(p, _)| p.chapter == a.pos.chapter && p.block == r.block);
        let mut intersect = |lo: usize, hi: usize| {
            if lo < r.bytes.end && hi > r.bytes.start {
                cuts.push(lo.max(r.bytes.start));
                cuts.push(hi.min(r.bytes.end));
            }
        };
        for (range, _) in &b.emphasis {
            intersect(range.start, range.end);
        }
        let marked = a
            .annotations
            .iter()
            .filter(|note| note.pos.chapter == a.pos.chapter && note.pos.block == r.block)
            .collect::<Vec<_>>();
        for note in &marked {
            intersect(note.pos.byte, note.end);
        }
        if let Some((p, end)) = active {
            intersect(p.byte, end);
        }
        cuts.retain(|byte| b.text.is_char_boundary(*byte));
        cuts.sort_unstable();
        cuts.dedup();
        let spans = cuts
            .windows(2)
            .map(|p| {
                let mut st = if b.heading { t.key() } else { t.text() };
                if let Some((_, strong)) = b.emphasis.iter().find(|(r, _)| r.contains(&p[0])) {
                    st = if *strong { st.bold() } else { st.italic() };
                }
                if marked.iter().any(|n| p[0] >= n.pos.byte && p[0] < n.end) {
                    st = t.selection();
                }
                if active.is_some_and(|(s, end)| p[0] >= s.byte && p[0] < end) {
                    st = t.selection().underline();
                }
                Span::styled(&b.text[p[0]..p[1]], st)
            })
            .collect::<Vec<_>>();
        let indent = if r.bytes.start == 0 && !b.heading {
            (a.spacing.indent as u16).min(col.saturating_sub(2))
        } else {
            0
        };
        Paragraph::new(Text::from_lines([Line::from_spans(spans)]))
            .render(area(left + indent, start + i as u16, col - indent, 1), f);
    }
    drop(artwork);
    let page = flow.page(start_line) + 1;
    let pages = flow.pages.len();
    drop(flow);
    let progress = format!("{}% of book", a.percentage());
    if !a.note.is_empty() {
        text(f, left, status_y, col, &clipped(&a.note, col), t.key());
    } else {
        let marked = if a.marks.contains(&a.pos) {
            "  ◆"
        } else {
            ""
        };
        text(
            f,
            left,
            status_y,
            col,
            &format!("Page {page} / {pages}{marked}"),
            t.dim(),
        );
        text(
            f,
            left + col.saturating_sub(width(&progress)),
            status_y,
            col.min(width(&progress)),
            &progress,
            t.dim(),
        );
    }
    paint(f, area(0, h - 1, w, 1), t.panel);
    if a.focus {
        button(a, f, pad, h - 1, w, "f  Leave focus", K::Char('f'));
    } else {
        let mut x = pad;
        if has_picture {
            x = button(a, f, x, h - 1, w - pad, "i  Image", K::Char('i'));
        }
        for (label, key) in [
            ("c  Contents", 'c'),
            ("/  Find", '/'),
            ("b  Mark", 'b'),
            ("m  Bookmarks", 'm'),
            ("f  Focus", 'f'),
            (",  Settings", ','),
            ("H  Notes", 'H'),
        ] {
            x = button(a, f, x, h - 1, w - pad, label, K::Char(key));
        }
        if x + 16 < w {
            button(a, f, w - 16, h - 1, w, "Space  Next →", K::Char(' '));
        }
    }
}

fn draw_sidebar(a: &Reader, f: &mut Frame, w: u16, top: u16, h: u16) {
    let t = a.palette;
    paint(f, area(0, top, w, h - top - 1), t.panel);
    for y in top..h - 1 {
        text(f, w - 1, y, 1, "│", Style::new().fg(t.rule));
    }
    let left = 2;
    let y = top + 1;
    let mut info_x = left;
    let has_cover = a.book.cover.is_some();
    let art_h = if has_cover && crate::cover::Cover::inline_supported() {
        if h >= 26 { 8 } else { 5 }
    } else {
        3
    };
    let art_w = (art_h * 4 / 3).max(6);
    if let Some(cover) = &a.book.cover {
        let r = area(left, y, art_w, art_h);
        if cover.draw(f, r, false, t.panel) {
            info_x += art_w + 2;
            hit(a, r, Hit::Key(K::Char('v')));
        }
    }
    let cw = w - info_x - 2;
    let mut lines = Vec::new();
    crate::flow::wrap(&a.book.title, cw as usize, |r| lines.push(&a.book.title[r]));
    let mut row = y;
    for s in lines.iter().take((art_h - 1) as usize) {
        text(f, info_x, row, cw, s, t.text().bold());
        row += 1;
    }
    if !a.book.author.is_empty() {
        crate::flow::wrap(&a.book.author, cw as usize, |r| {
            if row < y + art_h {
                text(f, info_x, row, cw, &a.book.author[r], t.dim());
                row += 1;
            }
        });
    }
    let head = y + art_h + 1;
    text(f, left, head, w - left - 2, "CONTENTS", t.key());
    let mut first = head + 2;
    if has_cover {
        text(f, left + 1, first, w - left - 3, "Cover  v", t.key());
        hit(a, area(1, first, w - 3, 1), Hit::Key(K::Char('v')));
        first += 1;
    }
    let count = (h.saturating_sub(first + 4)) as usize;
    let active = a.active_toc();
    let offset = active
        .saturating_sub(count / 2)
        .min(a.book.toc.len().saturating_sub(count));
    for (index, (name, _)) in a.book.toc.iter().enumerate().skip(offset).take(count) {
        let y = first + (index - offset) as u16;
        let selected = index == active;
        if selected {
            paint(f, area(1, y, w - 3, 1), t.selected);
        }
        text(f, 1, y, 2, if selected { "▌" } else { " " }, t.key());
        let (num, label) = section(name);
        let x = if num.is_empty() { left + 1 } else { left + 6 };
        if !num.is_empty() {
            text(f, left + 1, y, 4, num, t.dim());
        }
        text(
            f,
            x,
            y,
            w - x - 2,
            &clipped(label, w - x - 2),
            if selected { t.selection() } else { t.text() },
        );
        hit(a, area(1, y, w - 3, 1), Hit::Toc(index));
    }
    rule(f, left, h - 4, w - 2 * left - 1, t.rule);
    button(a, f, left, h - 3, w - 1, "m  Bookmarks", K::Char('m'));
    let m = a.marks.len().to_string();
    text(f, w - 3 - width(&m), h - 3, width(&m), &m, t.dim());
}

fn draw_panel(a: &Reader, f: &mut Frame, p: &Panel) {
    let t = a.palette;
    let (sw, sh) = (f.width(), f.height());
    let full = sw < 88 || sh < 22 || matches!(p.kind, Kind::Shelf | Kind::Cover | Kind::Picture(_));
    let w = if full { sw } else { (sw - 8).min(83) };
    let h = if full { sh } else { (sh - 4).min(33) };
    let x = (sw - w) / 2;
    let y = (sh - h) / 2;
    paint(f, area(x, y, w, h), t.panel);
    rule(f, x, y, w, t.accent);
    let inset = if w >= 46 { 3 } else { 1 };
    let left = x + inset;
    let cw = w - 2 * inset;
    let heading_width = cw.saturating_sub(6);
    text(
        f,
        left,
        y + 1,
        heading_width,
        &clipped(p.kind.title(), heading_width),
        t.text().bold(),
    );
    button(a, f, x + w - inset - 5, y + 1, x + w, "Esc ×", K::Escape);
    if p.kind == Kind::Shelf {
        let end = x + w - inset - 7;
        let mut at = button(
            a,
            f,
            left + 13,
            y + 1,
            end,
            if a.grid { "v List" } else { "v Grid" },
            K::Char('v'),
        );
        at = button(a, f, at, y + 1, end, "s Search all", K::Char('s'));
        at = button(a, f, at, y + 1, end, "o Open", K::Char('o'));
        button(a, f, at, y + 1, end, ", Settings", K::Char(','));
    }
    if matches!(p.kind, Kind::Cover | Kind::Picture(_)) {
        let mut artwork = a.illustrations.borrow_mut();
        let art = if let Kind::Picture(index) = p.kind {
            let chapter = &a.book.chapters[a.pos.chapter];
            let fig = &chapter.images[index];
            if !fig.bytes.is_empty() {
                text(
                    f,
                    left,
                    y + h - 3,
                    cw,
                    &clipped(fig.description(chapter), cw),
                    t.dim(),
                );
            }
            artwork
                .entry(index)
                .or_insert_with(|| a.book.illustration(a.pos.chapter, index))
                .as_ref()
        } else {
            a.book.cover.as_ref()
        };
        if let Some(cover) = art {
            let r = area(left, y + 3, cw, h.saturating_sub(6));
            cover.draw(f, r, true, t.panel);
            text(
                f,
                left,
                y + h - 2,
                cw,
                &clipped("Enter  Open in image viewer", cw),
                t.key(),
            );
            hit(a, area(left, y + h - 2, cw, 1), Hit::Key(K::Enter));
        } else {
            text(f, left, y + 3, cw, "Image unavailable", t.dim());
        }
        return;
    }
    let prompt = if p.location {
        "Path"
    } else if p.kind == Kind::NoteEditor {
        "Note"
    } else if matches!(p.kind, Kind::Find | Kind::LibrarySearch) {
        "Find"
    } else {
        "Filter"
    };
    let info = if p.kind == Kind::NoteEditor {
        "Selection".into()
    } else if p.editing {
        use unicode_segmentation::UnicodeSegmentation;
        let prefix = format!("{prompt}  ›  ");
        let mut room = cw.saturating_sub(width(&prefix) + 1);
        let mut at = p.query.len();
        for (i, cluster) in p.query.grapheme_indices(true).rev() {
            let Some(rest) = room.checked_sub(width(cluster)) else {
                break;
            };
            room = rest;
            at = i;
        }
        format!("{prefix}{}▏", &p.query[at..])
    } else if p.kind == Kind::Shelf {
        format!(
            "{} · {} book{}{}   Tab collections   / filter{}",
            crate::shelf::COLLECTIONS[p.collection],
            p.visible.len(),
            if p.visible.len() == 1 { "" } else { "s" },
            if p.chosen.keys.is_empty() {
                String::new()
            } else {
                format!(" · {} selected", p.chosen.keys.len())
            },
            if a.scanning { "   Scanning…" } else { "" }
        )
    } else if p.kind == Kind::Settings {
        "Use ← and → to adjust · changes save immediately".to_string()
    } else if p.kind == Kind::Files {
        p.directory.display().to_string()
    } else if p.kind == Kind::Help {
        "Right-click actions · Ctrl+K commands".into()
    } else {
        format!(
            "{} {}   ·   / filter",
            p.visible.len(),
            match p.kind {
                Kind::Shelf if p.visible.len() == 1 => "book",
                Kind::Shelf => "books",
                Kind::Marks => "saved",
                _ if p.visible.len() == 1 => "entry",
                _ => "entries",
            }
        )
    };
    text(
        f,
        left,
        y + 3,
        cw,
        &clipped(&info, cw),
        if p.editing { t.key() } else { t.dim() },
    );
    rule(f, left, y + 4, cw, t.rule);
    if p.kind == Kind::NoteEditor {
        let mut line = y + 5;
        if h >= 11
            && let Some(entry) = p.items.first()
        {
            crate::flow::wrap(&entry.title, cw as usize, |range| {
                if line < y + h - 4 {
                    text(f, left, line, cw, &entry.title[range], t.dim());
                    line += 1;
                }
            });
            line += 1;
        }
        let input = format!("{}▏", p.query);
        let mut rows = vec![];
        crate::flow::wrap(&input, cw as usize, |range| rows.push(range));
        for range in rows.iter().skip(
            rows.len()
                .saturating_sub((y + h - 2).saturating_sub(line) as usize),
        ) {
            text(f, left, line, cw, &input[range.clone()], t.text());
            line += 1;
        }
        text(f, left, y + h - 2, cw, "Enter save   Esc cancel", t.key());
        return;
    }
    a.columns.set(1);
    if p.kind == Kind::Shelf && a.grid && w >= 36 && h >= 14 && !p.visible.is_empty() {
        shelf_grid(a, f, p, left, cw, h);
        return;
    }
    let two = matches!(
        p.kind,
        Kind::Shelf
            | Kind::Find
            | Kind::Marks
            | Kind::Notes
            | Kind::Inspect
            | Kind::LibrarySearch
            | Kind::Settings
    ) && h >= 15;
    let stride = if two { 2 } else { 1 };
    let count = ((h.saturating_sub(7)) / stride).max(1) as usize;
    a.geometry.set(Geometry {
        list_rows: count,
        ..a.geometry.get()
    });
    let offset = p
        .selected
        .saturating_sub(count / 2)
        .min(p.visible.len().saturating_sub(count));
    let first = y + 5;
    for (i, item) in p.visible.iter().enumerate().skip(offset).take(count) {
        let entry = &p.items[*item];
        let row = first + (i - offset) as u16 * stride;
        let chosen = matches!(&entry.target,Target::Book(id) if p.chosen.keys.contains(id));
        let sel = i == p.selected || chosen;
        if sel {
            paint(f, area(x + 1, row, w - 2, stride), t.selected);
        }
        let st = if sel { t.selection() } else { t.text() };
        text(
            f,
            x + 1,
            row,
            1,
            if chosen {
                "✓"
            } else if sel {
                "▌"
            } else {
                " "
            },
            t.key(),
        );
        let tx = left.max(x + 2);
        let avail = x + w - inset - tx;
        if p.kind == Kind::Help {
            let split = (avail / 2).min(24);
            text(f, tx, row, split, &clipped(&entry.title, split), t.key());
            text(
                f,
                tx + split + 1,
                row,
                avail - split - 1,
                &clipped(&entry.detail, avail - split - 1),
                st,
            );
        } else {
            let inline =
                if !two && !entry.detail.is_empty() && (avail >= 48 || p.kind == Kind::Settings) {
                    width(&entry.detail).saturating_add(2).min(avail / 2)
                } else {
                    0
                };
            text(
                f,
                tx,
                row,
                avail - inline,
                &clipped(&entry.title, avail - inline),
                st,
            );
            if two {
                text(
                    f,
                    tx,
                    row + 1,
                    avail,
                    &clipped(&entry.detail, avail),
                    t.dim(),
                );
            }
            if inline > 0 {
                text(
                    f,
                    tx + avail - inline,
                    row,
                    inline,
                    &clipped(&entry.detail, inline),
                    t.dim(),
                );
            }
        }
        hit(a, area(x + 1, row, w - 2, stride), Hit::Item(i));
    }
    if p.visible.is_empty() {
        let s = match (p.kind, p.query.is_empty()) {
            (Kind::LibrarySearch, true) => "Type to search the text of every book.",
            (Kind::Notes, true) => "Select text, then h to highlight or a to annotate.",
            (Kind::Find, true) => "Type a word or phrase to search this book.",
            (Kind::Marks, true) => "Press b while reading to save a bookmark.",
            _ => "No matches.",
        };
        text(f, left, first, cw, &clipped(s, cw), t.dim());
    }
    let bottom = y + h - 2;
    let hint = if !a.note.is_empty() {
        a.note.clone()
    } else if p.location {
        "Enter  Open path".into()
    } else {
        match p.kind {
            Kind::Find | Kind::LibrarySearch => format!(
                "{}{} {}   ↑↓ choose   Enter jump",
                p.visible.len(),
                if p.capped { "+" } else { "" },
                if p.visible.len() == 1 {
                    "match"
                } else {
                    "matches"
                }
            ),
            Kind::Shelf => "Enter Read   Right-click Actions   r Scan   o Open".into(),
            Kind::Settings => "← → Adjust   Del Unwatch folder   Esc Back".into(),
            Kind::Inspect => "Enter Read   Esc Bookshelf".into(),
            Kind::Notes => "Enter Jump   Del Remove".into(),
            Kind::NoteEditor => "Enter Save   Esc Cancel".into(),
            Kind::Marks => "Enter  Jump     Del  Remove".into(),
            Kind::Files => "Enter Open   / Filter   Ctrl+L Path   w Watch folder".into(),
            Kind::Help => "↑↓  Scroll".into(),
            Kind::Cover | Kind::Picture(_) => String::new(),
            Kind::Contents => "Enter  Jump     ↑↓  Choose".into(),
        }
    };
    text(f, left, bottom, cw, &clipped(&hint, cw), t.key());
}

fn shelf_grid(a: &Reader, f: &mut Frame, p: &Panel, left: u16, cw: u16, h: u16) {
    let t = a.palette;
    let cols = (cw / 25).clamp(1, 7) as usize;
    let cell_w = cw / cols as u16;
    let rows = ((h - 7) / 11).clamp(1, 5) as usize;
    let cell_h = ((h - 7) / rows as u16).min(16);
    let count = rows * cols;
    let top = (p.selected / cols)
        .saturating_sub(rows / 2)
        .min(p.visible.len().div_ceil(cols).saturating_sub(rows))
        * cols;
    a.columns.set(cols);
    a.geometry.set(Geometry {
        list_rows: count,
        ..a.geometry.get()
    });
    let mut cache = a.thumbnails.borrow_mut();
    let ids = p
        .visible
        .iter()
        .skip(top)
        .take(count)
        .filter_map(|i| match &p.items[*i].target {
            Target::Book(key) => Some(key.as_str()),
            _ => None,
        })
        .collect::<std::collections::BTreeSet<_>>();
    cache.retain(|key, _| ids.contains(key.as_str()));
    for (n, item) in p.visible.iter().skip(top).take(count).enumerate() {
        let entry = &p.items[*item];
        let Target::Book(key) = &entry.target else {
            continue;
        };
        let Some(row) = a.shelf_rows.get(key) else {
            continue;
        };
        let x = left + (n % cols) as u16 * cell_w;
        let y = 5 + (n / cols) as u16 * cell_h;
        let chosen = p.chosen.keys.contains(key);
        let selected = top + n == p.selected;
        let bg = if selected || chosen {
            t.selected
        } else {
            t.panel
        };
        let bounds = area(x, y, cell_w - 1, cell_h);
        paint(f, bounds, bg);
        hit(a, bounds, Hit::Item(top + n));
        if selected || chosen {
            text(f, x, y, 1, if chosen { "✓" } else { "▌" }, t.key());
        }
        let art = area(x + 1, y, cell_w - 3, cell_h - 4);
        if crate::cover::Cover::inline_supported()
            && !cache.contains_key(key)
            && let Some(path) = crate::store::thumbnail(&row.digest)
            && let Ok(bytes) = std::fs::read(path)
            && let Some(cover) = crate::cover::Cover::decode(&bytes)
        {
            cache.insert(key.clone(), cover);
        }
        if !cache
            .get(key)
            .is_some_and(|cover| cover.draw(f, art, false, bg))
        {
            let mid = art.x + art.width / 2;
            let n = art.height.min((art.width - 2) / 2);
            let block = area(mid - n, y, n * 2, art.height);
            paint(f, block, t.bg);
            for line in 0..art.height {
                text(f, block.x, y + line, 1, "│", t.key());
            }
            let initials = row
                .title
                .split_whitespace()
                .filter_map(|s| s.chars().next())
                .take(2)
                .collect::<String>();
            text(
                f,
                mid.saturating_sub(1),
                y + art.height / 2,
                n,
                &initials,
                t.key(),
            );
        }
        let title = if selected {
            t.selection()
        } else {
            t.text().bold()
        };
        let width = cell_w - 3;
        text(
            f,
            x + 1,
            y + cell_h - 4,
            width,
            &clipped(&row.title, width),
            title,
        );
        text(
            f,
            x + 1,
            y + cell_h - 3,
            width,
            &clipped(
                if row.author.is_empty() {
                    "Unknown author"
                } else {
                    &row.author
                },
                width,
            ),
            t.dim(),
        );
        let progress = if row.percent == 100 {
            "Finished".into()
        } else if row.percent == 0 {
            "Unread".into()
        } else {
            format!("{}%", row.percent)
        };
        text(f, x + 1, y + cell_h - 2, 8, &progress, t.key());
        let bars = (width - 10) as usize;
        let read = (bars * row.percent.min(100)) / 100;
        text(
            f,
            x + 10,
            y + cell_h - 2,
            bars as u16,
            &"━".repeat(read),
            t.key(),
        );
        text(
            f,
            x + 10 + read as u16,
            y + cell_h - 2,
            (bars - read) as u16,
            &"─".repeat(bars - read),
            t.dim(),
        );
    }
    let hint = if !a.note.is_empty() {
        &a.note
    } else if cw >= 71 {
        "Enter Read   Right-click Actions   i Details   r Scan   Ctrl+K Commands"
    } else if cw >= 48 {
        "Enter Read   Right-click Actions   i Info   r Scan"
    } else {
        "Enter Read   Ctrl+K Actions"
    };
    text(f, left, h - 2, cw, &clipped(hint, cw), t.key());
}
