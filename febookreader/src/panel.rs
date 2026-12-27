use crate::backend::literal;
use crate::book::{Book, Position};
use crate::store::ShelfItem;
use anyhow::{Context, Result};
use std::path::{Path, PathBuf};

#[derive(Copy, Clone, Eq, PartialEq, Debug)]
pub enum Kind {
    Shelf,
    Settings,
    Notes,
    NoteEditor,
    LibrarySearch,
    Inspect,
    Contents,
    Cover,
    Picture(usize),
    Marks,
    Find,
    Files,
    Help,
}

impl Kind {
    pub fn title(self) -> &'static str {
        match self {
            Self::Shelf => "Bookshelf",
            Self::Settings => "Reading settings",
            Self::Notes => "Highlights and notes",
            Self::NoteEditor => "Edit note",
            Self::LibrarySearch => "Search all books",
            Self::Inspect => "Book details",
            Self::Cover => "Book cover",
            Self::Picture(_) => "Illustration",
            Self::Contents => "Contents",
            Self::Marks => "Bookmarks",
            Self::Find => "Find in book",
            Self::Files => "Open a book",
            Self::Help => "Keyboard shortcuts",
        }
    }
}

#[derive(Clone)]
pub enum Target {
    Cover,
    Location(Position),
    Book(String),
    LibraryMatch(String, Position, usize),
    Setting(crate::actions::Action),
    File(PathBuf),
    Directory(PathBuf),
    Match(Position, usize),
    Help,
}
#[derive(Clone)]
pub struct Entry {
    pub title: String,
    pub detail: String,
    pub target: Target,
}
impl Entry {
    pub fn new(title: impl Into<String>, detail: impl Into<String>, target: Target) -> Self {
        Self {
            title: title.into(),
            detail: detail.into(),
            target,
        }
    }
}
pub struct Panel {
    pub kind: Kind,
    pub query: String,
    pub editing: bool,
    pub location: bool,
    pub selected: usize,
    pub items: Vec<Entry>,
    pub visible: Vec<usize>,
    pub capped: bool,
    pub directory: PathBuf,
    pub chosen: f_suite_ui::Selection,
    pub collection: usize,
}
impl Panel {
    pub fn new(kind: Kind) -> Self {
        Self {
            kind,
            query: String::new(),
            editing: matches!(kind, Kind::Find | Kind::NoteEditor | Kind::LibrarySearch),
            location: false,
            selected: 0,
            items: vec![],
            visible: vec![],
            capped: false,
            directory: PathBuf::new(),
            chosen: Default::default(),
            collection: 0,
        }
    }
    pub fn selected_item(&self) -> Option<&Entry> {
        self.items.get(*self.visible.get(self.selected)?)
    }
    pub fn refresh(&mut self, book: &Book) {
        self.selected = 0;
        if self.kind == Kind::Find {
            self.items.clear();
            self.capped = false;
            let q = self.query.trim();
            if !q.is_empty()
                && let Some(re) = literal(q)
            {
                #[cfg(feature = "frankensuite")]
                let candidates = book.candidates(q);
                'chapters: for (chapter, ch) in book.chapters.iter().enumerate() {
                    for (block, b) in ch.blocks.iter().enumerate() {
                        #[cfg(feature = "frankensuite")]
                        if !candidates.includes(chapter, block) {
                            continue;
                        }
                        for m in re.find_iter(&b.text) {
                            if self.items.len() == 500 {
                                self.capped = true;
                                break 'chapters;
                            }
                            let p = Position {
                                chapter,
                                block,
                                byte: m.start(),
                                image: None,
                            };
                            self.items.push(Entry::new(
                                excerpt(&b.text, m.start()),
                                &ch.title,
                                Target::Match(p, m.end()),
                            ));
                        }
                    }
                }
            }
        }
        let q = if matches!(
            self.kind,
            Kind::Find | Kind::LibrarySearch | Kind::NoteEditor
        ) || self.location
        {
            String::new()
        } else {
            self.query.to_lowercase()
        };
        self.visible = self
            .items
            .iter()
            .enumerate()
            .filter(|(_, e)| {
                q.is_empty()
                    || e.title.to_lowercase().contains(&q)
                    || e.detail.to_lowercase().contains(&q)
            })
            .map(|(i, _)| i)
            .collect();
    }
    pub fn shelf(&mut self, mut rows: Vec<ShelfItem>) {
        match self.collection {
            1 => rows.retain(|row| (1..100).contains(&row.percent)),
            2 => rows.sort_by_key(|row| std::cmp::Reverse(row.added)),
            3 => rows.retain(|row| row.percent == 0),
            4 => rows.retain(|row| row.percent == 100),
            _ => {}
        }
        self.items = rows
            .into_iter()
            .map(|r| {
                let author = if r.author.is_empty() {
                    "Unknown author"
                } else {
                    &r.author
                };
                Entry::new(
                    r.title,
                    format!("{}%  ·  {author}", r.percent),
                    Target::Book(r.key),
                )
            })
            .collect()
    }
    pub fn contents(&mut self, book: &Book) {
        self.items = book
            .toc
            .iter()
            .map(|(l, p)| Entry::new(l, "", Target::Location(*p)))
            .collect();
        if book.cover.is_some() {
            self.items
                .insert(0, Entry::new("Cover", "Artwork", Target::Cover));
        }
    }
    pub fn marks(&mut self, book: &Book, marks: &[Position]) {
        self.items = marks
            .iter()
            .map(|p| {
                let p = book.clamp(*p);
                let ch = &book.chapters[p.chapter];
                Entry::new(
                    p.image.map_or_else(
                        || excerpt(&ch.blocks[p.block].text, p.byte),
                        |index| ch.images[index].description(ch).to_owned(),
                    ),
                    &ch.title,
                    Target::Location(p),
                )
            })
            .collect()
    }
    pub fn files(&mut self, dir: &Path) -> Result<()> {
        let dir = dir
            .canonicalize()
            .with_context(|| format!("Open {}", dir.display()))?;
        let mut items = Vec::new();
        for e in std::fs::read_dir(&dir).with_context(|| format!("Read {}", dir.display()))? {
            let e = e?;
            let name = e.file_name().to_string_lossy().into_owned();
            if name.starts_with('.') {
                continue;
            }
            let path = e.path();
            if path.is_dir() {
                items.push(Entry::new(name, "Folder", Target::Directory(path)));
            } else if path
                .extension()
                .and_then(|v| v.to_str())
                .is_some_and(|v| matches!(v.to_ascii_lowercase().as_str(), "epub" | "txt"))
            {
                items.push(Entry::new(name, "", Target::File(path)));
            }
        }
        items.sort_by_cached_key(|e| {
            (
                !matches!(e.target, Target::Directory(_)),
                e.title.to_lowercase(),
            )
        });
        if let Some(parent) = dir.parent() {
            items.insert(
                0,
                Entry::new("..", "Parent folder", Target::Directory(parent.into())),
            );
        }
        self.items = items;
        self.directory = dir;
        self.location = false;
        self.editing = false;
        self.query.clear();
        Ok(())
    }
    pub fn help(&mut self) {
        self.items = HELP
            .iter()
            .map(|(k, desc)| Entry::new(*k, *desc, Target::Help))
            .collect()
    }
    pub fn step(&mut self, delta: isize) {
        self.selected = self
            .selected
            .saturating_add_signed(delta)
            .min(self.visible.len().saturating_sub(1));
    }
}
pub fn excerpt(s: &str, at: usize) -> String {
    let at = s.floor_char_boundary(at.min(s.len()));
    let lo = s[..at].char_indices().rev().nth(18).map_or(0, |(i, _)| i);
    let hi = s[at..]
        .char_indices()
        .nth(94)
        .map_or(s.len(), |(i, _)| at + i);
    format!(
        "{}{}{}",
        if lo > 0 { "…" } else { "" },
        &s[lo..hi],
        if hi < s.len() { "…" } else { "" }
    )
}
const HELP: &[(&str, &str)] = &[
    ("Space / → / PgDn", "Next page"),
    ("← / PgUp", "Previous page"),
    ("j k / ↓ ↑", "Scroll one line"),
    ("[  ]", "Previous or next section"),
    ("g  G", "Start or end of this section"),
    ("c", "Table of contents"),
    ("v", "View the cover"),
    ("i  or  click", "Enlarge a page illustration"),
    ("/  or  Ctrl+F", "Find text throughout this book"),
    ("n  N", "Next or previous search match"),
    ("Backspace", "Return after a jump"),
    ("b", "Set or remove a bookmark here"),
    ("m", "Browse bookmarks"),
    ("l", "Bookshelf"),
    ("Tab / v", "Shelf collection / grid or list"),
    ("Ctrl+K / Shift+F10", "Commands / item actions"),
    ("Right click", "Actions on a book or word"),
    (",", "Reading settings and folders"),
    ("Shift / Ctrl click", "Select a range / toggle a book"),
    ("Space in Shelf", "Toggle a book for bulk actions"),
    ("s", "Search all books on your shelf"),
    ("h  a  H", "Highlight / annotate / view notes"),
    ("y  d", "Copy selection / look up word in Wiktionary"),
    ("w in Open", "Watch/unwatch the current folder"),
    ("i in Shelf", "Inspect book and file location"),
    ("o", "Open a local EPUB or text file"),
    ("f", "Toggle focus mode"),
    ("−  +", "Narrow or widen the reading column"),
    ("Ctrl+T", "Cycle Omarchy, Parchment and Midnight palettes"),
    ("/  in a list", "Filter items"),
    ("Ctrl+L  in Open", "Type or paste a file or folder path"),
    ("Esc", "Close the current panel"),
    ("? / F1", "Keyboard shortcuts"),
    ("q / Ctrl+Q", "Quit"),
];
