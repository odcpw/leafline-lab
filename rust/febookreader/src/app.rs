use crate::actions::Action;
use crate::book::{Book, Position, SAMPLE};
use crate::flow::{Flow, Spacing};
use crate::panel::{Entry, excerpt};
use crate::panel::{Kind, Panel, Target};
use crate::store::Store;
use crate::store::{Annotation, Metadata, ShelfItem};
use crate::theme::{self, Theme};
use crate::ui::{Geometry, Hit};
use anyhow::{Context, Result};
use f_suite_ui::terminal::runtime::subscription::{StopSignal, Subscription};
use f_suite_ui::terminal::{
    Cmd, Event, Frame, KeyCode as K, KeyEvent, KeyEventKind, Model, MouseButton, MouseEventKind,
};
use notify::Watcher;
use std::cell::{Cell, RefCell};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::mpsc::Sender;
use std::sync::{
    Arc,
    atomic::{AtomicU64, Ordering},
};
use std::time::Duration;

pub enum Msg {
    Input(Event),
    Loaded(String, Result<Box<Book>, String>),
    Theme,
    Notice(String),
    Scan,
    Scanned(Vec<Metadata>, usize),
    LibraryMatches(u64, Vec<Entry>),
}
impl From<Event> for Msg {
    fn from(e: Event) -> Self {
        Self::Input(e)
    }
}

pub struct Reader {
    pub db: Store,
    pub key: String,
    pub book: Book,
    pub pos: Position,
    pub marks: Vec<Position>,
    pub panel: Option<Panel>,
    pub last_shelf: Option<Panel>,
    pub palette: Theme,
    pub mode: usize,
    pub margin: usize,
    pub spacing: Spacing,
    pub menu: f_suite_ui::Menu<Action>,
    pub annotations: Vec<Annotation>,
    pub grid: bool,
    pub columns: Cell<usize>,
    pub shelf_rows: BTreeMap<String, ShelfItem>,
    pub illustrations: RefCell<BTreeMap<usize, Option<crate::cover::Cover>>>,
    pub thumbnails: RefCell<BTreeMap<String, crate::cover::Cover>>,
    pub scanning: bool,
    pub rescan: bool,
    pub watch_roots: Arc<Vec<PathBuf>>,
    pub search_generation: Arc<AtomicU64>,
    pub search_scope: Arc<Vec<ShelfItem>>,
    pending_match: Option<(Position, usize)>,
    pub previous_click: Option<(usize, std::time::Instant)>,
    drag: Option<(Position, usize)>,
    pub width: usize,
    pub focus: bool,
    pub note: String,
    pub loading: bool,
    pub flow: RefCell<Flow>,
    pub geometry: Cell<Geometry>,
    pub hits: RefCell<Vec<(f_suite_ui::terminal::layout::Rect, Hit)>>,
    pub highlight: Option<(Position, usize)>,
    history: Vec<Position>,
    searches: Vec<(Position, usize)>,
    search_index: usize,
    pub theme_path: PathBuf,
    pub last_dir: PathBuf,
}
pub fn file_key(path: &Path) -> Result<String> {
    Ok(path
        .canonicalize()
        .with_context(|| format!("Open {}", path.display()))?
        .to_str()
        .context("Book path is not UTF-8")?
        .into())
}
impl Reader {
    pub fn new(db: Store, key: String, book: Book) -> Result<Self> {
        let (id, pos) = db.enter(&key, &book)?;
        let marks = db.reading_marks(&id, &book)?;
        let annotations = db.reading_notes(&id, &book)?;
        let settings = db.preferences()?;
        let setting = |key: &str, default| settings.get(key).copied().unwrap_or(default);
        let grid = setting("grid", 1) != 0;
        let margin = setting("margin", 3).min(10);
        let spacing = Spacing {
            paragraph: setting("paragraph", 1).min(3),
            indent: setting("indent", 0).min(8),
            line: setting("line", 0).min(1),
        };

        let mode = setting("palette", 0) % 3;
        let width = setting("width", 72).clamp(32, 110);
        let focus = setting("focus", 0) != 0;
        let theme_path = theme::colors_path();
        let palette = Theme::load(mode, &theme_path);
        let flow = RefCell::new(Flow::new(&book, pos.chapter, width, 24, spacing));
        let last_dir = if key == SAMPLE {
            dirs::download_dir()
                .filter(|d| d.is_dir())
                .or_else(dirs::home_dir)
                .unwrap_or_else(|| PathBuf::from("."))
        } else {
            Path::new(&key).parent().unwrap_or(Path::new(".")).into()
        };
        Ok(Self {
            db,
            key: id,
            spacing,
            margin,
            annotations,
            grid,
            columns: Cell::new(1),
            shelf_rows: BTreeMap::new(),
            thumbnails: RefCell::default(),
            illustrations: RefCell::default(),
            scanning: false,
            rescan: false,
            watch_roots: Default::default(),
            search_generation: Arc::new(AtomicU64::new(0)),
            search_scope: Arc::default(),
            pending_match: None,
            previous_click: None,
            drag: None,
            menu: Default::default(),
            book,
            pos,
            marks,
            panel: None,
            last_shelf: None,
            palette,
            mode,
            width,
            focus,
            note: String::new(),
            loading: false,
            flow,
            geometry: Cell::new(Geometry::default()),
            hits: RefCell::default(),
            highlight: None,
            history: vec![],
            searches: vec![],
            search_index: 0,
            theme_path,
            last_dir,
        })
    }
    pub fn ensure_flow(&self, width: usize) {
        let height = self.geometry.get().body.height.max(1) as usize;
        let mut flow = self.flow.borrow_mut();
        if flow.chapter == self.pos.chapter
            && flow.width == width
            && flow.spacing == self.spacing
            && (flow.height == height || flow.resize_text(height))
        {
            return;
        }
        if flow.chapter != self.pos.chapter {
            self.illustrations.borrow_mut().clear();
        }
        *flow = Flow::new(&self.book, self.pos.chapter, width, height, self.spacing);
    }

    pub fn active_toc(&self) -> usize {
        self.book
            .toc
            .partition_point(|(_, p)| {
                (p.chapter, p.block, p.byte) <= (self.pos.chapter, self.pos.block, self.pos.byte)
            })
            .saturating_sub(1)
    }
    pub fn percentage(&self) -> u8 {
        let f = self.flow.borrow();
        if self.pos.chapter + 1 == self.book.chapters.len()
            && f.next_page(f.line(self.pos)) >= f.rows.len()
        {
            100
        } else {
            self.book.progress(self.pos)
        }
    }
    fn remember(&mut self) {
        if self.history.last() != Some(&self.pos) {
            if self.history.len() == 64 {
                self.history.remove(0);
            }
            self.history.push(self.pos);
        }
    }
    fn go(&mut self, pos: Position, jump: bool) -> Result<()> {
        if jump {
            self.remember();
        }
        self.pos = self.book.clamp(pos);
        if self.highlight.is_some_and(|(p, _)| p != self.pos) {
            self.highlight = None;
        }
        self.ensure_flow(self.geometry.get().body.width.max(2) as usize);
        self.db
            .save(&self.key, self.book.stored(self.pos), self.percentage())
    }
    fn scroll(&mut self, step: isize, page: bool) -> Result<()> {
        let flow = self.flow.borrow();
        let line = flow.line(self.pos);
        let chapter = self.pos.chapter;
        let mut index = if !page {
            line.saturating_add_signed(step)
        } else if step > 0 {
            flow.next_page(line)
        } else {
            let page = flow.page(line);
            if line > flow.pages[page] {
                flow.pages[page]
            } else {
                flow.pages[page.saturating_sub(1)]
            }
        };
        // Blank spacing rows never become a persisted reading position.
        while let Some(row) = flow.rows.get(index) {
            if !row.gap() || index == 0 {
                break;
            }
            index = index.saturating_add_signed(step.signum());
        }
        let target = if step < 0 && line == 0 && chapter > 0 {
            let prev = Flow::new(
                &self.book,
                chapter - 1,
                flow.width,
                flow.height,
                self.spacing,
            );
            prev.position(if page {
                *prev.pages.last().unwrap()
            } else {
                prev.rows.len() - 1
            })
        } else if index >= flow.rows.len() {
            if chapter + 1 < self.book.chapters.len() {
                self.book.chapter_start(chapter + 1)
            } else if page {
                self.pos
            } else {
                flow.position(flow.rows.len() - 1)
            }
        } else {
            flow.position(index)
        };
        drop(flow);
        self.highlight = None;
        self.go(target, false)
    }
    pub fn show_library(&mut self) -> Result<()> {
        self.panel(Kind::Shelf)
    }
    pub fn panel(&mut self, kind: Kind) -> Result<()> {
        self.search_generation.fetch_add(1, Ordering::Relaxed);
        self.previous_click = None;
        if matches!(
            kind,
            Kind::Files | Kind::LibrarySearch | Kind::Settings | Kind::Help
        ) {
            if self.panel.as_ref().is_some_and(|p| p.kind == Kind::Shelf) {
                self.last_shelf = self.panel.take();
            }
        } else {
            self.last_shelf = None;
        }
        let mut p = Panel::new(kind);
        match kind {
            Kind::Shelf => {
                self.panel = Some(p);
                return self.refresh_shelf();
            }
            Kind::Settings => self.settings(&mut p)?,
            Kind::Notes => {
                for note in &self.annotations {
                    let pos = self.book.clamp(note.pos);
                    let chapter = &self.book.chapters[pos.chapter];
                    let excerpt = excerpt(&chapter.blocks[pos.block].text, pos.byte);
                    p.items.push(Entry::new(
                        if note.note.is_empty() {
                            &excerpt
                        } else {
                            &note.note
                        },
                        if note.note.is_empty() {
                            &chapter.title
                        } else {
                            &excerpt
                        },
                        Target::Match(pos, note.end),
                    ));
                }
            }
            Kind::LibrarySearch => self.search_scope = Arc::new(self.db.shelf()?),
            Kind::Inspect | Kind::NoteEditor => {}
            Kind::Marks => {
                self.marks = self.db.reading_marks(&self.key, &self.book)?;
                p.marks(&self.book, &self.marks);
            }
            Kind::Contents => p.contents(&self.book),
            Kind::Files => p.files(&self.last_dir)?,
            Kind::Help => p.help(),
            Kind::Find | Kind::Cover | Kind::Picture(_) => {}
        }
        p.refresh(&self.book);
        if kind == Kind::Contents {
            p.selected = self.active_toc() + usize::from(self.book.cover.is_some());
        }
        self.panel = Some(p);
        Ok(())
    }
    pub fn mark(&mut self) -> Result<()> {
        let pos = self.highlight.map_or(self.pos, |x| x.0);
        let on = !self.marks.contains(&pos);
        self.db.set_mark(&self.key, self.book.stored(pos), on)?;
        self.marks = self.db.reading_marks(&self.key, &self.book)?;
        self.note = if on {
            "Bookmark saved"
        } else {
            "Bookmark removed"
        }
        .into();
        Ok(())
    }
    fn find_again(&mut self, delta: isize) -> Result<()> {
        if self.searches.is_empty() {
            return self.panel(Kind::Find);
        }
        self.search_index =
            (self.search_index as isize + delta).rem_euclid(self.searches.len() as isize) as usize;
        let found = self.searches[self.search_index];
        self.highlight = Some(found);
        self.note = format!("Match {} of {}", self.search_index + 1, self.searches.len());
        self.go(found.0, true)
    }
    pub fn open_key(&mut self, key: String) -> Cmd<Msg> {
        if self.loading {
            return Cmd::none();
        }
        self.loading = true;
        self.note = "Opening book…".into();
        Cmd::task(move || {
            let result = Book::interactive(&key)
                .map(Box::new)
                .map_err(|e| format!("{e:#}"));
            Msg::Loaded(key, result)
        })
    }
    fn loaded(&mut self, key: String, book: Book) -> Result<()> {
        let (id, pos) = self.db.enter(&key, &book)?;
        let marks = self.db.reading_marks(&id, &book)?;
        self.annotations = self.db.reading_notes(&id, &book)?;
        if key != SAMPLE
            && let Some(dir) = Path::new(&key).parent()
        {
            self.last_dir = dir.into();
        }
        self.illustrations.borrow_mut().clear();
        let body = self.geometry.get().body;
        self.flow.replace(Flow::new(
            &book,
            pos.chapter,
            body.width.max(2) as usize,
            body.height.max(1) as usize,
            self.spacing,
        ));
        self.key = id;
        self.book = book;
        self.pos = pos;
        self.marks = marks;
        self.panel = None;
        self.last_shelf = None;
        self.history.clear();
        self.searches.clear();
        self.highlight = None;
        self.note.clear();
        if let Some((pos, end)) = self.pending_match.take() {
            let p = self.book.clamp(pos);
            let s = &self.book.chapters[p.chapter].blocks[p.block].text;
            if p == pos && end <= s.len() && s.is_char_boundary(end) {
                self.highlight = Some((pos, end));
                self.go(pos, false)?;
            }
        }
        Ok(())
    }
    fn show_picture(&mut self, index: usize) -> Result<()> {
        // A page turn and click can arrive together before the next redraw.
        let flow = self.flow.borrow();
        if !flow
            .visible(flow.line(self.pos))
            .any(|(_, r)| r.image == Some(index))
        {
            return Ok(());
        }
        drop(flow);
        if crate::cover::Cover::inline_supported() {
            self.panel(Kind::Picture(index))
        } else {
            self.book
                .illustration(self.pos.chapter, index)
                .context("Cannot read this illustration")?
                .open_desktop()?;
            self.note = "Illustration opened in image viewer".into();
            Ok(())
        }
    }
    fn show_cover(&mut self) -> Result<()> {
        let cover = self
            .book
            .cover
            .as_ref()
            .context("This book has no cover artwork")?;
        if crate::cover::Cover::inline_supported() {
            self.panel(Kind::Cover)
        } else {
            cover.open_desktop()?;
            self.note = "Cover opened in image viewer".into();
            Ok(())
        }
    }
    pub fn activate(&mut self) -> Result<Cmd<Msg>> {
        let Some(p) = &mut self.panel else {
            return Ok(Cmd::none());
        };
        if p.kind == Kind::NoteEditor {
            let text = p.query.clone();
            self.save_annotation(Some(&text))?;
            self.panel = None;
            return Ok(Cmd::none());
        }
        if let Kind::Picture(index) = p.kind {
            self.illustrations
                .borrow()
                .get(&index)
                .and_then(Option::as_ref)
                .context("Cannot read this illustration")?
                .open_desktop()?;
            return Ok(Cmd::none());
        }
        if p.kind == Kind::Cover {
            if let Some(c) = &self.book.cover {
                c.open_desktop()?;
            }
            return Ok(Cmd::none());
        }
        let target = if p.location {
            let name = p.query.trim();
            let path = if name == "~" {
                dirs::home_dir().context("No home directory")?
            } else if let Some(rel) = name.strip_prefix("~/") {
                dirs::home_dir().context("No home directory")?.join(rel)
            } else {
                p.directory.join(name)
            };
            if path.is_dir() {
                Target::Directory(path)
            } else {
                Target::File(path)
            }
        } else if let Some(e) = p.selected_item() {
            e.target.clone()
        } else {
            return Ok(Cmd::none());
        };
        match target {
            Target::Location(pos) => {
                self.panel = None;
                self.go(pos, true)?;
            }
            Target::Match(pos, end) => {
                self.searches = p
                    .visible
                    .iter()
                    .map(|idx| &p.items[*idx])
                    .filter_map(|e| {
                        if let Target::Match(p, end) = e.target {
                            Some((p, end))
                        } else {
                            None
                        }
                    })
                    .collect();
                self.search_index = p.selected;
                self.highlight = Some((pos, end));
                self.panel = None;
                self.go(pos, true)?;
            }
            Target::File(path) => return Ok(self.open_key(file_key(&path)?)),
            Target::Book(key) => return self.act(Action::Open(key)),
            Target::LibraryMatch(path, pos, end) => {
                self.pending_match = Some((pos, end));
                return Ok(self.open_key(path));
            }
            Target::Setting(action) => return self.act(action),
            Target::Directory(path) => {
                p.kind = Kind::Files;
                p.files(&path)?;
                p.refresh(&self.book);
                self.last_dir = p.directory.clone();
            }
            Target::Cover => self.show_cover()?,
            Target::Help => {}
        }
        Ok(Cmd::none())
    }
    pub fn key(&mut self, k: KeyEvent) -> Result<Cmd<Msg>> {
        if k.kind == KeyEventKind::Release {
            return Ok(Cmd::none());
        }
        let code = k.code;
        if k.ctrl() && matches!(code, K::Char('q' | 'c')) {
            return Ok(Cmd::quit());
        }
        if self.loading {
            return Ok(Cmd::none());
        }
        self.note.clear();
        self.previous_click = None;
        if f_suite_ui::palette_key(&k) || f_suite_ui::context_key(&k) {
            if !self
                .panel
                .as_ref()
                .is_some_and(|p| p.kind == Kind::NoteEditor)
            {
                self.show_actions(None, f_suite_ui::palette_key(&k));
            }
            return Ok(Cmd::none());
        }
        if k.ctrl() && code == K::Char('t') {
            let mode = (self.mode + 1) % 3;
            self.db.set_preference("palette", mode)?;
            self.mode = mode;
            self.palette = Theme::load(mode, &self.theme_path);
            self.note = theme::NAMES[mode].into();
            return Ok(Cmd::none());
        }
        if let Some(p) = &mut self.panel {
            let step = self.geometry.get().list_rows.max(1) as isize;
            let cols = if p.kind == Kind::Shelf {
                self.columns.get().max(1) as isize
            } else {
                1
            };
            match code {
                K::Escape
                    if p.editing
                        && !matches!(
                            p.kind,
                            Kind::Find | Kind::LibrarySearch | Kind::NoteEditor
                        ) =>
                {
                    p.editing = false;
                    p.location = false;
                    p.query.clear();
                    p.refresh(&self.book);
                }
                K::Escape => {
                    self.search_generation.fetch_add(1, Ordering::Relaxed);
                    self.panel = self.last_shelf.take();
                    self.refresh_shelf()?;
                }
                K::Enter => return self.activate(),
                K::Up => p.step(-cols),
                K::Down => p.step(cols),
                K::Left | K::Right if p.kind == Kind::Settings => {
                    if let Some(Target::Setting(Action::Setting(pref))) =
                        p.selected_item().map(|e| e.target.clone())
                    {
                        return self.change(pref, if code == K::Left { -1 } else { 1 });
                    }
                }
                K::Left if cols > 1 => p.step(-1),
                K::Right if cols > 1 => p.step(1),
                K::PageUp => p.step(-step),
                K::PageDown => p.step(step),
                K::Char('l') if k.ctrl() && p.kind == Kind::Files => {
                    p.location = true;
                    p.editing = true;
                    p.query.clear();
                    p.refresh(&self.book);
                }
                K::Char('u') if k.ctrl() && p.editing => {
                    p.query.clear();
                    p.refresh(&self.book);
                    if p.kind == Kind::LibrarySearch {
                        return self.search_shelf();
                    }
                }
                K::Char(c) if p.editing && !k.ctrl() && !k.alt() => {
                    if p.query.len() < 2048 {
                        p.query.push(c);
                        p.chosen.clear();
                        p.refresh(&self.book);
                        if p.kind == Kind::LibrarySearch {
                            return self.search_shelf();
                        }
                    }
                }
                K::Backspace if p.editing => {
                    p.query.pop();
                    p.refresh(&self.book);
                    if p.kind == Kind::LibrarySearch {
                        return self.search_shelf();
                    }
                }
                K::Char('/') if p.kind != Kind::Help => {
                    p.editing = true;
                }
                K::Home | K::Char('g') => p.selected = 0,
                K::End | K::Char('G') => p.selected = p.visible.len().saturating_sub(1),
                K::Char('j') => p.step(cols),
                K::Char('k') => p.step(-cols),
                K::Char(',') => self.panel(Kind::Settings)?,
                K::Char('s') => self.panel(Kind::LibrarySearch)?,
                K::Char(' ') if p.kind == Kind::Shelf => {
                    let selected = p.selected;
                    self.shelf_click(selected, f_suite_ui::terminal::Modifiers::CTRL, false);
                }
                K::Char('v') if p.kind == Kind::Shelf => return self.act(Action::Grid),
                K::Char('r') if p.kind == Kind::Shelf => return self.scan(),
                K::Char('w') if p.kind == Kind::Files => {
                    let dir = p.directory.clone();
                    return self.act(Action::Folder(dir));
                }
                K::Delete if p.kind == Kind::Settings => {
                    if let Some(Target::Directory(path)) =
                        p.selected_item().map(|e| e.target.clone())
                    {
                        return self.act(Action::Folder(path));
                    }
                }
                K::Char('i') if p.kind == Kind::Shelf => {
                    if let Some(item) = self.chosen_books().first() {
                        return self.act(Action::Inspect(item.clone()));
                    }
                }
                K::Tab | K::BackTab if p.kind == Kind::Shelf => {
                    let i = (p.collection + if code == K::Tab { 1 } else { 4 }) % 5;
                    return self.act(Action::Collection(i));
                }
                K::Delete if p.kind == Kind::Shelf => {
                    let rows = self.chosen_books();
                    if !rows.is_empty() {
                        return self.act(Action::Hide(rows));
                    }
                }
                K::Delete if p.kind == Kind::Notes => {
                    if let Some(Target::Match(pos, _)) = p.selected_item().map(|e| &e.target) {
                        self.db
                            .annotate(&self.key, self.book.stored(*pos), 0, None)?;
                        self.annotations = self.db.reading_notes(&self.key, &self.book)?;
                        self.panel(Kind::Notes)?;
                    }
                }
                K::Char('q') => return Ok(Cmd::quit()),
                K::Char('o') if p.kind == Kind::Shelf => self.panel(Kind::Files)?,
                K::Delete if p.kind == Kind::Marks => {
                    if let Some(Target::Location(pos)) = p.selected_item().map(|e| e.target.clone())
                    {
                        self.db.set_mark(&self.key, self.book.stored(pos), false)?;
                        self.marks = self.db.reading_marks(&self.key, &self.book)?;
                        p.marks(&self.book, &self.marks);
                        p.refresh(&self.book);
                    }
                }
                K::Char('?') | K::F(1) => {
                    if p.kind == Kind::Help {
                        self.panel = self.last_shelf.take();
                        self.refresh_shelf()?;
                    } else {
                        self.panel(Kind::Help)?;
                    }
                }
                _ => {}
            }
            return Ok(Cmd::none());
        }
        if k.ctrl() && code == K::Char('f') {
            self.panel(Kind::Find)?;
            return Ok(Cmd::none());
        }
        if k.ctrl() || k.alt() {
            return Ok(Cmd::none());
        }
        match code {
            K::Char('q') => return Ok(Cmd::quit()),
            K::Char(' ') | K::PageDown | K::Right => self.scroll(1, true)?,
            K::PageUp | K::Left => self.scroll(-1, true)?,
            K::Char('j') | K::Down => self.scroll(1, false)?,
            K::Char('k') | K::Up => self.scroll(-1, false)?,
            K::Char('[') => self.go(
                self.book.chapter_start(self.pos.chapter.saturating_sub(1)),
                true,
            )?,
            K::Char(']') => self.go(
                self.book
                    .chapter_start((self.pos.chapter + 1).min(self.book.chapters.len() - 1)),
                true,
            )?,
            K::Char('g') | K::Home => self.go(self.book.chapter_start(self.pos.chapter), true)?,
            K::Char('G') | K::End => {
                let f = self.flow.borrow();
                let end = f.position(*f.pages.last().unwrap());
                drop(f);
                self.go(end, true)?;
            }
            K::Backspace => {
                if let Some(pos) = self.history.pop() {
                    self.highlight = None;
                    self.go(pos, false)?;
                }
            }
            K::Char('b') => self.mark()?,
            K::Char('s') => self.panel(Kind::LibrarySearch)?,
            K::Char(',') => self.panel(Kind::Settings)?,
            K::Char('h') => return self.act(Action::Highlight),
            K::Char('H') => self.panel(Kind::Notes)?,
            K::Char('a') => return self.act(Action::Annotate),
            K::Char('y') => return self.act(Action::Copy),
            K::Char('d') => return self.act(Action::Lookup),
            K::Char('m') => self.panel(Kind::Marks)?,
            K::Char('c') => self.panel(Kind::Contents)?,
            K::Char('v') => self.show_cover()?,
            K::Char('i') => {
                let index = self.hits.borrow().iter().find_map(|(_, hit)| match hit {
                    Hit::Image(i) => Some(*i),
                    _ => None,
                });
                self.show_picture(index.context("No illustration on this page")?)?;
            }
            K::Char('l') => {
                self.panel(Kind::Shelf)?;
                return self.scan();
            }
            K::Char('o') => self.panel(Kind::Files)?,
            K::Char('/') => self.panel(Kind::Find)?,
            K::Char('n') => self.find_again(1)?,
            K::Char('N') => self.find_again(-1)?,
            K::Char('?') | K::F(1) => self.panel(Kind::Help)?,
            K::Char('f') => {
                self.focus = !self.focus;
                self.db.set_preference("focus", self.focus as usize)?;
            }
            K::Char(c @ ('+' | '=' | '-')) => {
                self.width = self
                    .width
                    .saturating_add_signed(if c == '-' { -4 } else { 4 })
                    .clamp(32, 110);
                self.db.set_preference("width", self.width)?;
                self.note = format!("Reading width · {} columns", self.width);
            }
            K::Escape => {
                self.highlight = None;
            }
            _ => {}
        }
        Ok(Cmd::none())
    }
    fn event(&mut self, event: Event) -> Result<Cmd<Msg>> {
        if self.menu.is_open()
            && matches!(
                event,
                Event::Key(_) | Event::Mouse(_) | Event::Paste(_) | Event::Resize { .. }
            )
        {
            if let Some(action) = self.menu.input(&event) {
                return self.act(action);
            }
            return Ok(Cmd::none());
        }
        match event {
            Event::Key(k) => return self.key(k),
            Event::Focus(true) => self.palette = Theme::load(self.mode, &self.theme_path),
            Event::Paste(e) => {
                if let Some(p) = &mut self.panel
                    && p.editing
                {
                    p.query.extend(
                        e.text
                            .chars()
                            .filter(|c| !c.is_control())
                            .take(2048usize.saturating_sub(p.query.len())),
                    );
                    p.refresh(&self.book);
                    if p.kind == Kind::LibrarySearch {
                        return self.search_shelf();
                    }
                }
            }
            Event::Mouse(e) if !self.loading => match e.kind {
                MouseEventKind::ScrollUp | MouseEventKind::ScrollDown => {
                    let step = if e.kind == MouseEventKind::ScrollUp {
                        -3
                    } else {
                        3
                    };
                    if let Some(p) = &mut self.panel {
                        p.step(step);
                    } else {
                        self.scroll(step, false)?;
                    }
                }
                MouseEventKind::Drag(MouseButton::Left) if self.panel.is_none() => {
                    if let (Some((start, a)), Some((end, b))) = (self.drag, self.word(e.x, e.y))
                        && start.block == end.block
                        && start.chapter == end.chapter
                    {
                        self.highlight = Some((start.min(end), a.max(b)));
                    }
                }
                MouseEventKind::Up(MouseButton::Left) => self.drag = None,
                MouseEventKind::Down(MouseButton::Left | MouseButton::Right) => {
                    let right = e.kind == MouseEventKind::Down(MouseButton::Right);
                    let hit = self
                        .hits
                        .borrow()
                        .iter()
                        .rev()
                        .find(|(r, _)| r.contains(e.x, e.y))
                        .map(|(_, h)| *h);
                    if let Some(Hit::Item(i)) = hit {
                        self.shelf_click(i, e.modifiers, right);
                    }
                    if self.panel.is_none() {
                        let word = self.word(e.x, e.y);
                        if !right
                            || !matches!((self.highlight,word),(Some((p,end)),Some((q,_))) if p.chapter==q.chapter && p.block==q.block && p.byte<=q.byte && q.byte<end)
                        {
                            self.highlight = word.map(|(p, end)| {
                                self.annotations
                                    .iter()
                                    .find(|n| {
                                        n.pos.chapter == p.chapter
                                            && n.pos.block == p.block
                                            && n.pos.byte <= p.byte
                                            && p.byte < n.end
                                    })
                                    .map_or((p, end), |n| (n.pos, n.end))
                            });
                        }
                        self.drag = if right { None } else { word };
                    }
                    if right {
                        self.previous_click = None;
                        if !self
                            .panel
                            .as_ref()
                            .is_some_and(|p| p.kind == Kind::NoteEditor)
                        {
                            self.show_actions(Some((e.x, e.y)), false);
                        }
                        return Ok(Cmd::none());
                    }
                    match hit {
                        Some(Hit::Key(key)) => {
                            if key != K::Escape
                                && let Some(p) = &mut self.panel
                            {
                                p.editing = false;
                            }
                            return self.key(KeyEvent::new(key));
                        }
                        Some(Hit::Image(i)) => self.show_picture(i)?,
                        Some(Hit::Toc(i)) => self.go(self.book.toc[i].1, true)?,
                        Some(Hit::Item(i)) => {
                            let double = self.previous_click.is_some_and(|(last, t)| {
                                last == i && t.elapsed() < Duration::from_millis(440)
                            });
                            self.previous_click = e
                                .modifiers
                                .is_empty()
                                .then(|| (i, std::time::Instant::now()));
                            if e.modifiers.is_empty()
                                && (double
                                    || self
                                        .panel
                                        .as_ref()
                                        .is_some_and(|p| p.kind == Kind::Settings))
                            {
                                self.previous_click = None;
                                return self.activate();
                            }
                        }
                        _ => {}
                    }
                }
                _ => {}
            },
            _ => {}
        }
        Ok(Cmd::none())
    }
}
impl Model for Reader {
    type Message = Msg;
    fn init(&mut self) -> Cmd<Msg> {
        self.scan().unwrap_or_else(|err| {
            self.note = err.to_string();
            Cmd::none()
        })
    }
    fn update(&mut self, msg: Msg) -> Cmd<Msg> {
        let res = match msg {
            Msg::Input(e) => self.event(e),
            Msg::Scan => self.scan(),
            Msg::Notice(text) => {
                self.note = text;
                Ok(Cmd::none())
            }
            Msg::Scanned(books, skipped) => self.update_shelf(books, skipped).and_then(|_| {
                if self.rescan {
                    self.scan()
                } else if self
                    .panel
                    .as_ref()
                    .is_some_and(|p| p.kind == Kind::LibrarySearch)
                {
                    self.search_scope = Arc::new(self.db.shelf()?);
                    self.search_shelf()
                } else {
                    Ok(Cmd::none())
                }
            }),
            Msg::LibraryMatches(generation, items) => {
                self.search_finished(generation, items);
                Ok(Cmd::none())
            }
            Msg::Loaded(key, result) => {
                self.loading = false;
                if result.is_err() {
                    self.pending_match = None;
                }
                result
                    .map_err(anyhow::Error::msg)
                    .and_then(|book| self.loaded(key, *book))
                    .map(|_| Cmd::none())
            }
            Msg::Theme => {
                self.palette = Theme::load(self.mode, &self.theme_path);
                Ok(Cmd::none())
            }
        };
        res.unwrap_or_else(|e| {
            self.note = format!("{e:#}");
            Cmd::none()
        })
    }
    fn view(&self, f: &mut Frame) {
        crate::ui::draw(self, f);
        let t = self.palette;
        self.menu
            .draw(f, t.text().bg(t.panel), t.selection(), t.key().bg(t.panel));
    }
    fn subscriptions(&self) -> Vec<Box<dyn Subscription<Msg>>> {
        let mut subs: Vec<Box<dyn Subscription<Msg>>> = vec![];
        if !self.watch_roots.is_empty() {
            subs.push(Box::new(crate::shelf::FolderWatch(
                self.watch_roots.clone(),
            )));
        }
        if self.mode == 0
            && self
                .theme_path
                .parent()
                .and_then(Path::parent)
                .is_some_and(Path::is_dir)
        {
            subs.push(Box::new(ThemeWatch(self.theme_path.clone())));
        }
        subs
    }
}
struct ThemeWatch(PathBuf);
impl Subscription<Msg> for ThemeWatch {
    fn id(&self) -> u64 {
        1
    }
    fn run(&self, sender: Sender<Msg>, stop: StopSignal) {
        let path = self.0.clone();
        let Some(root) = self.0.parent().and_then(Path::parent) else {
            return;
        };
        let Ok(mut watcher) =
            notify::recommended_watcher(move |e: notify::Result<notify::Event>| {
                if let Ok(e) = e
                    && !matches!(e.kind, notify::EventKind::Access(_))
                    && e.paths.iter().any(|p| {
                        path.starts_with(p)
                            || p.file_name().is_some_and(|n| n == "theme.generation")
                    })
                {
                    let _ = sender.send(Msg::Theme);
                }
            })
        else {
            return;
        };
        if watcher
            .watch(root, notify::RecursiveMode::Recursive)
            .is_ok()
        {
            while !stop.wait_timeout(Duration::from_secs(86400)) {}
        }
    }
}
