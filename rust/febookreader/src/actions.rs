use crate::{
    app::{Msg, Reader},
    book::{Position, SAMPLE},
    panel::{Entry, Kind, Panel, Target},
    store::ShelfItem,
};
use anyhow::{Context, Result, ensure};
use f_suite_ui::terminal::{Cmd, KeyCode as K, KeyEvent};
use std::io::Write;
use std::path::Path;
use std::process::{Command, Stdio};
use unicode_segmentation::UnicodeSegmentation;
use unicode_width::UnicodeWidthStr;

#[derive(Clone, Copy, Debug)]
pub enum Preference {
    Width,
    Margin,
    Paragraph,
    Indent,
    Line,
    Theme,
    Grid,
    Catalogue,
    Reset,
}
#[derive(Clone)]
pub enum Action {
    Key(K),
    Open(String),
    Reveal(String),
    Inspect(ShelfItem),
    ResetProgress(Vec<ShelfItem>),
    Finish(Vec<ShelfItem>, bool),
    Hide(Vec<ShelfItem>),
    ConfirmHide(Vec<ShelfItem>),
    Back,
    Grid,
    Collection(usize),
    Refresh,
    Folder(std::path::PathBuf),
    Setting(Preference),
    Settings,
    Highlight,
    Annotate,
    Copy,
    Lookup,
    RemoveAnnotation,
    Mark,
    Activate,
}

impl Reader {
    pub fn settings(&self, p: &mut Panel) -> Result<()> {
        use Preference::*;
        let quantity = |count: usize, unit: &str| {
            format!("{count} {unit}{}", if count == 1 { "" } else { "s" })
        };
        let rows = [
            (Width, "Text width", quantity(self.width, "column")),
            (Margin, "Side margins", quantity(self.margin, "column")),
            (
                Paragraph,
                "Paragraph gap",
                quantity(self.spacing.paragraph, "blank line"),
            ),
            (
                Indent,
                "First line indent",
                quantity(self.spacing.indent, "column"),
            ),
            (Line, "Line spacing", format!("{}×", self.spacing.line + 1)),
            (Theme, "Palette", crate::theme::NAMES[self.mode].to_string()),
            (
                Grid,
                "Shelf view",
                if self.grid { "Cover grid" } else { "List" }.into(),
            ),
            (
                Catalogue,
                "Discover catalogue EPUBs",
                if self.db.preference("catalogue", 1)? != 0 {
                    "On"
                } else {
                    "Off"
                }
                .into(),
            ),
        ];
        for (pref, label, value) in rows {
            p.items.push(Entry::new(
                label,
                value,
                Target::Setting(Action::Setting(pref)),
            ));
        }
        p.items.push(Entry::new(
            "Add a book folder",
            "Press w inside a folder",
            Target::Setting(Action::Key(K::Char('o'))),
        ));
        for folder in self.db.roots()? {
            p.items.push(Entry::new(
                "Watching",
                folder.display().to_string(),
                Target::Directory(folder),
            ));
        }
        p.items.push(Entry::new(
            "Restore defaults",
            "Retain books and folders",
            Target::Setting(Action::Setting(Reset)),
        ));
        Ok(())
    }
    pub fn change(&mut self, pref: Preference, dir: isize) -> Result<Cmd<Msg>> {
        use Preference::*;
        let cycle = |val: usize, lo: usize, hi: usize, step: isize| -> usize {
            let v = val as isize + dir * step;
            if v < lo as isize {
                hi
            } else if v > hi as isize {
                lo
            } else {
                v as usize
            }
        };
        let mut catalogue = self.db.preference("catalogue", 1)?;
        match pref {
            Width => self.width = cycle(self.width, 32, 110, 2),
            Margin => self.margin = cycle(self.margin, 0, 10, 1),
            Paragraph => self.spacing.paragraph = cycle(self.spacing.paragraph, 0, 3, 1),
            Indent => self.spacing.indent = cycle(self.spacing.indent, 0, 8, 1),
            Line => self.spacing.line = cycle(self.spacing.line, 0, 1, 1),
            Theme => self.mode = cycle(self.mode, 0, 2, 1),
            Grid => self.grid = !self.grid,
            Catalogue => catalogue = usize::from(catalogue == 0),
            Reset => {
                self.mode = 0;
                self.width = 72;
                self.margin = 3;
                self.focus = false;
                self.grid = true;
                self.spacing = Default::default();
                catalogue = 1;
            }
        }
        for (key, value) in [
            ("palette", self.mode),
            ("width", self.width),
            ("margin", self.margin),
            ("focus", self.focus as usize),
            ("paragraph", self.spacing.paragraph),
            ("indent", self.spacing.indent),
            ("line", self.spacing.line),
            ("grid", self.grid as usize),
            ("catalogue", catalogue),
        ] {
            if self.db.preference(key, usize::MAX)? != value {
                self.db.set_preference(key, value)?;
            }
        }
        self.palette = crate::theme::Theme::load(self.mode, &self.theme_path);
        if self
            .panel
            .as_ref()
            .is_some_and(|p| p.kind == Kind::Settings)
        {
            let index = self.panel.as_ref().unwrap().selected;
            self.panel(Kind::Settings)?;
            self.panel.as_mut().unwrap().selected = index;
        }
        if matches!(pref, Catalogue | Reset) {
            return self.scan();
        }
        Ok(Cmd::none())
    }
    pub fn word(&self, x: u16, y: u16) -> Option<(Position, usize)> {
        let rect = self.geometry.get().body;
        if !rect.contains(x, y) {
            return None;
        }
        let flow = self.flow.borrow();
        let dy = usize::from(y - rect.y);
        let (_, row) = flow
            .visible(flow.line(self.pos))
            .find(|(top, _)| *top == dy)?;
        if row.image.is_some() {
            return None;
        }
        let block = &self.book.chapters[self.pos.chapter].blocks[row.block];
        let mut start = if row.bytes.start == 0 && !block.heading {
            self.spacing.indent
        } else {
            0
        };
        let dx = (x - rect.x) as usize;
        for (i, g) in block.text[row.bytes.clone()].grapheme_indices(true) {
            let end = start + g.width();
            if (start..end).contains(&dx) {
                let byte = row.bytes.start + i;
                let (first, word) = block
                    .text
                    .unicode_word_indices()
                    .find(|(i, word)| (*i..*i + word.len()).contains(&byte))?;
                return Some((
                    Position {
                        chapter: self.pos.chapter,
                        block: row.block,
                        byte: first,
                        image: None,
                    },
                    first + word.len(),
                ));
            }
            start = end;
        }
        None
    }
    pub fn selection(&self) -> (Position, usize) {
        self.highlight.unwrap_or_else(|| {
            let f = self.flow.borrow();
            let first = f.line(self.pos);
            let Some(row) = f
                .visible(first)
                .map(|(_, r)| r)
                .find(|r| r.image.is_none() && !r.gap())
            else {
                return (self.pos, self.pos.byte);
            };
            (
                Position {
                    block: row.block,
                    byte: row.bytes.start,
                    image: None,
                    ..self.pos
                },
                row.bytes.end,
            )
        })
    }
    fn selected_text(&self) -> Result<&str> {
        let (pos, end) = self.selection();
        let text = self.book.chapters[pos.chapter].blocks[pos.block]
            .text
            .get(pos.byte..end)
            .unwrap_or("")
            .trim();
        ensure!(!text.is_empty(), "Select a word or line");
        Ok(text)
    }
    pub fn save_annotation(&mut self, note: Option<&str>) -> Result<()> {
        let (pos, end) = self.selection();
        self.selected_text()?;
        self.db
            .annotate(&self.key, self.book.stored(pos), end, note)?;
        self.annotations = self.db.reading_notes(&self.key, &self.book)?;
        self.note = if note.is_none() {
            "Highlight removed"
        } else if note == Some("") {
            "Highlighted"
        } else {
            "Note saved"
        }
        .into();
        self.highlight = None;
        Ok(())
    }

    pub fn show_actions(&mut self, anchor: Option<(u16, u16)>, palette: bool) {
        use Action::*;
        let mut items = vec![];
        let mut title = String::from("Reading");
        let mut push = |action: Action, label: &str, shortcut: &str| {
            items.push((action, label.to_string(), shortcut.to_string()))
        };
        if let Some(p) = &self.panel {
            title = p.kind.title().into();
            let on_item = anchor.is_none_or(|(x, y)| {
                self.hits
                    .borrow()
                    .iter()
                    .any(|(r, hit)| matches!(hit, crate::ui::Hit::Item(_)) && r.contains(x, y))
            });
            if p.kind == Kind::Shelf {
                let books = if on_item { self.chosen_books() } else { vec![] };
                if books.len() == 1 {
                    let item = &books[0];
                    title = item.title.clone();
                    push(Open(item.key.clone()), "Continue reading", "Enter");
                    push(Inspect(item.clone()), "Book details", "i");
                    if item.path != SAMPLE {
                        push(Reveal(item.key.clone()), "Show in folder", "");
                    }
                } else if !books.is_empty() {
                    title = format!("{} books", books.len());
                }
                if !books.is_empty() {
                    let finish = books.iter().any(|b| b.percent < 100);
                    push(
                        if finish {
                            Finish(books.clone(), true)
                        } else {
                            ResetProgress(books.clone())
                        },
                        if finish {
                            "Mark as finished"
                        } else {
                            "Mark as unread…"
                        },
                        "",
                    );
                    push(Hide(books), "Remove from shelf…", "Del");
                }
                push(
                    Grid,
                    if self.grid { "List view" } else { "Cover grid" },
                    "v",
                );
                for (i, label) in crate::shelf::COLLECTIONS.iter().enumerate() {
                    push(Collection(i), label, "");
                }
                push(Refresh, "Scan folders", "r");
            } else if p.kind != Kind::Help {
                if on_item && let Some(e) = p.selected_item() {
                    title = e.title.clone();
                    push(Activate, "Open selection", "Enter");
                }
                if p.kind == Kind::Files {
                    push(
                        Folder(p.directory.clone()),
                        "Toggle watch on current folder",
                        "w",
                    );
                }
                if on_item
                    && matches!(p.kind, Kind::Files | Kind::Settings)
                    && let Some(e) = p.selected_item()
                    && e.title != ".."
                    && let Target::Directory(dir) = &e.target
                {
                    if p.kind == Kind::Settings {
                        push(Folder(dir.clone()), "Stop watching folder", "Del");
                    } else if !dir.is_symlink() {
                        push(Folder(dir.clone()), "Toggle watch on selected folder", "");
                    }
                }
                if on_item && matches!(p.kind, Kind::Marks | Kind::Notes) {
                    push(Key(K::Delete), "Remove selected entry", "Del");
                }
            }
        } else if anchor.is_none() || self.highlight.is_some() {
            let (pos, _) = self.selection();
            if let Ok(text) = self.selected_text() {
                title = f_suite_ui::clipped(text, 38);
            }
            push(
                Mark,
                if self.marks.contains(&pos) {
                    "Remove bookmark"
                } else {
                    "Bookmark here"
                },
                "b",
            );
            if self.selected_text().is_ok() {
                if self.annotations.iter().any(|n| n.pos == pos) {
                    push(RemoveAnnotation, "Remove highlight and note", "");
                } else {
                    push(Highlight, "Highlight", "h");
                }
                push(Annotate, "Add or edit note…", "a");
                push(Copy, "Copy selection", "y");
                push(Lookup, "Look up on Wiktionary ↗", "d");
            }
        }
        if palette || self.panel.is_none() {
            for (c, label) in [
                ('m', "Bookmarks"),
                ('H', "Highlights and notes"),
                ('c', "Contents"),
                ('f', "Focus mode"),
                ('/', "Find in book"),
                ('l', "Bookshelf"),
            ] {
                push(Key(K::Char(c)), label, &c.to_string());
            }
        }
        push(Key(K::Char('s')), "Search all books", "s");
        push(Key(K::Char('o')), "Open book…", "o");
        push(Settings, "Reading settings", ",");
        if palette {
            push(Key(K::Char('?')), "Keyboard shortcuts", "?");
            self.menu.palette("Leafline commands", items);
        } else {
            self.menu.open(title, items, anchor);
        }
    }

    fn current_path(&self, key: &str) -> Result<String> {
        self.db
            .shelf()?
            .into_iter()
            .find(|book| book.key == key)
            .map(|item| item.path)
            .context("Book no longer on shelf")
    }
    pub fn act(&mut self, action: Action) -> Result<Cmd<Msg>> {
        use Action::*;
        match action {
            Key(key) => {
                if matches!(key, K::Char('s' | 'o')) {
                    self.panel(if key == K::Char('s') {
                        Kind::LibrarySearch
                    } else {
                        Kind::Files
                    })?;
                    return Ok(Cmd::none());
                }
                if key != K::Delete {
                    self.panel = None;
                }
                return self.key(KeyEvent::new(key));
            }
            Activate => return self.activate(),
            Back => {}
            Open(key) => return Ok(self.open_key(self.current_path(&key)?)),
            Grid => return self.change(Preference::Grid, 1),
            Settings => self.panel(Kind::Settings)?,
            Setting(p) => return self.change(p, 1),
            Collection(index) => {
                if let Some(p) = &mut self.panel {
                    p.collection = index;
                    p.chosen.clear();
                    self.refresh_shelf()?;
                }
            }
            Refresh => return self.scan(),
            Folder(path) => {
                self.db.toggle_folder(&path)?;
                let watching = self.db.roots()?.contains(&path);
                self.note = format!(
                    "{} · {}",
                    if watching {
                        "Watching"
                    } else {
                        "Stopped watching"
                    },
                    path.display()
                );
                if self
                    .panel
                    .as_ref()
                    .is_some_and(|p| p.kind == Kind::Settings)
                {
                    self.panel(Kind::Settings)?;
                }
                return self.scan();
            }
            Reveal(key) => {
                let path = self.current_path(&key)?;
                let dir = Path::new(&path).parent().context("No containing folder")?;
                ensure!(dir.is_dir(), "Folder unavailable");
                desktop(dir)?;
            }
            Inspect(item) => {
                self.last_shelf = self.panel.take();
                let mut p = Panel::new(Kind::Inspect);
                for (label, value) in [
                    ("Title", item.title),
                    (
                        "Author",
                        if item.author.is_empty() {
                            "Unknown".into()
                        } else {
                            item.author
                        },
                    ),
                    ("Progress", format!("{}%", item.percent)),
                    ("Location", item.path.clone()),
                ] {
                    p.items
                        .push(Entry::new(value, label, Target::Book(item.key.clone())));
                }
                p.refresh(&self.book);
                self.panel = Some(p);
            }
            Hide(books) => self.menu.confirm(
                format!("Remove {} from shelf?", books.len()),
                Back,
                ConfirmHide(books),
                "Remove · keep files and notes",
            ),
            ConfirmHide(rows) => {
                self.db.change_status(&rows, None)?;
                self.refresh_shelf()?;
                self.note = "Removed from shelf · files and notes kept".into();
            }
            ResetProgress(rows) => self.menu.confirm(
                format!("Reset progress for {}?", rows.len()),
                Back,
                Finish(rows, false),
                "Mark unread · keep notes",
            ),
            Finish(rows, finished) => {
                self.db.change_status(&rows, Some(finished))?;
                if !finished && rows.iter().any(|r| r.key == self.key) {
                    self.pos = self.book.start;
                    self.highlight = None;
                    self.ensure_flow(self.geometry.get().body.width.max(2) as usize);
                    self.db.save(&self.key, self.book.stored(self.pos), 0)?;
                }
                self.refresh_shelf()?;
                self.note = if finished {
                    "Marked finished"
                } else {
                    "Marked unread"
                }
                .into();
            }
            Mark => self.mark()?,
            Highlight => {
                let (pos, _) = self.selection();
                if self.annotations.iter().any(|n| n.pos == pos) {
                    self.note = "Already highlighted · a edits the note".into();
                } else {
                    self.save_annotation(Some(""))?;
                }
            }
            RemoveAnnotation => self.save_annotation(None)?,
            Annotate => {
                let text = self.selected_text()?.to_string();
                let (pos, end) = self.selection();
                self.highlight = Some((pos, end));
                let mut panel = Panel::new(Kind::NoteEditor);
                panel.query = self
                    .annotations
                    .iter()
                    .find(|n| n.pos == pos)
                    .map(|n| n.note.clone())
                    .unwrap_or_default();
                panel.items.push(Entry::new(text, "", Target::Help));
                panel.refresh(&self.book);
                self.panel = Some(panel);
            }
            Copy => {
                let text = self.selected_text()?.to_string();
                ensure!(text.len() <= 65536, "Selection too large for clipboard");
                return Ok(Cmd::task(move || {
                    let result = copy(&text);
                    Msg::Notice(result.map_or_else(
                        |error| format!("Copy failed · {error}"),
                        |_| "Copied to clipboard".into(),
                    ))
                }));
            }
            Lookup => {
                let word = self
                    .selected_text()?
                    .unicode_words()
                    .next()
                    .context("Select a word first")?;
                let encoded = crate::backend::encode_word(word);
                desktop(format!("https://en.wiktionary.org/wiki/{encoded}"))?;
            }
        }
        Ok(Cmd::none())
    }
}
fn desktop(target: impl AsRef<std::ffi::OsStr>) -> Result<()> {
    let mut child = Command::new("xdg-open")
        .arg(target)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()?;
    std::thread::spawn(move || {
        let _ = child.wait();
    });
    Ok(())
}

fn copy(text: &str) -> Result<()> {
    let mut child = Command::new("wl-copy")
        .stdin(Stdio::piped())
        .stderr(Stdio::null())
        .stdout(Stdio::null())
        .spawn()
        .context("Start wl-copy")?;
    let mut pipe = child.stdin.take().context("Open clipboard input")?;
    let value = text.to_owned();
    let writer = std::thread::spawn(move || pipe.write_all(value.as_bytes()));
    let start = std::time::Instant::now();
    let status = loop {
        if let Some(status) = child.try_wait()? {
            break status;
        }
        if start.elapsed() > std::time::Duration::from_secs(3) {
            let _ = child.kill();
            let _ = child.wait();
            anyhow::bail!("Clipboard did not respond");
        }
        std::thread::sleep(std::time::Duration::from_millis(20));
    };
    ensure!(status.success(), "Clipboard unavailable");
    writer
        .join()
        .map_err(|_| anyhow::anyhow!("Clipboard write failed"))??;
    Ok(())
}
