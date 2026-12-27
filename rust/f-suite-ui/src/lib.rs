//! Keyboard and pointer driven actions for the Omarchy f-apps.
//! Actions are typed and owned so the row under a menu can safely move.
#[cfg(feature = "franken")]
pub use ftui as terminal;
#[cfg(not(feature = "franken"))]
pub mod terminal;

use std::cell::Cell;
use terminal::{
    layout::Rect, widgets::paragraph::Paragraph, Event, Frame, KeyCode as K, KeyEvent,
    KeyEventKind, Modifiers, MouseButton, MouseEventKind as Mouse, Style, Widget,
};
use unicode_segmentation::UnicodeSegmentation;
use unicode_width::UnicodeWidthStr;

pub fn palette_key(k: &KeyEvent) -> bool {
    k.kind == KeyEventKind::Press
        && k.modifiers.contains(Modifiers::CTRL)
        && matches!(k.code, K::Char('k' | 'K'))
}
pub fn context_key(k: &KeyEvent) -> bool {
    k.kind == KeyEventKind::Press && k.modifiers.contains(Modifiers::SHIFT) && k.code == K::F(10)
}

pub fn clipped(s: &str, width: usize) -> String {
    if s.width() <= width {
        return s.to_owned();
    }
    if width == 0 {
        return String::new();
    }
    let mut out = String::new();
    let mut used = 0;
    for g in s.graphemes(true) {
        used += g.width();
        if used >= width {
            break;
        }
        out.push_str(g);
    }
    out.push('…');
    out
}

/// Retain selection by key after sorting or replacing data. A removed item
/// loses selection rather than quietly targeting its neighbour.
pub fn retain_row<T, K: PartialEq>(rows: &[T], key: &K, id: impl Fn(&T) -> K) -> Option<usize> {
    rows.iter().position(|row| id(row) == *key)
}
#[derive(Debug, Clone)]
pub struct Menu<A> {
    title: String,
    items: Vec<(A, String, String)>,
    filtered: Vec<usize>,
    cursor: usize,
    query: String,
    palette: bool,
    anchor: Option<(u16, u16)>,
    drawn: Cell<(Rect, usize)>,
}

impl<A> Default for Menu<A> {
    fn default() -> Self {
        Self {
            title: String::new(),
            items: vec![],
            filtered: vec![],
            cursor: 0,
            query: String::new(),
            palette: false,
            anchor: None,
            drawn: Cell::default(),
        }
    }
}
impl<A: Clone> Menu<A> {
    pub fn open(
        &mut self,
        title: impl Into<String>,
        items: Vec<(A, String, String)>,
        anchor: Option<(u16, u16)>,
    ) {
        *self = Self {
            title: title.into(),
            filtered: (0..items.len()).collect(),
            items,
            anchor,
            ..Default::default()
        };
    }
    pub fn palette(&mut self, title: impl Into<String>, items: Vec<(A, String, String)>) {
        self.open(title, items, None);
        self.palette = true;
    }
    pub fn is_open(&self) -> bool {
        !self.items.is_empty()
    }
    pub fn close(&mut self) {
        *self = Self::default()
    }
    fn filter(&mut self) {
        let q = self.query.to_lowercase();
        self.filtered = self
            .items
            .iter()
            .enumerate()
            .filter(|(_, (_, label, key))| {
                let text = format!("{label} {key}").to_lowercase();
                q.split_whitespace().all(|w| text.contains(w))
            })
            .map(|(i, _)| i)
            .collect();
        self.cursor = 0;
        self.drawn.set(Default::default());
    }
    fn activate(&mut self) -> Option<A> {
        let result = self.items[*self.filtered.get(self.cursor)?].0.clone();
        self.close();
        Some(result)
    }
    fn step(&mut self, delta: isize) {
        self.cursor = self
            .cursor
            .saturating_add_signed(delta)
            .min(self.filtered.len().saturating_sub(1))
    }
    pub fn input(&mut self, event: &Event) -> Option<A> {
        if !self.is_open() {
            return None;
        }
        let (rows, offset) = self.drawn.get();
        match event {
            Event::Key(k) if k.kind != KeyEventKind::Release => match k.code {
                K::Escape => self.close(),
                K::Enter if k.kind == KeyEventKind::Press => return self.activate(),
                K::Up => self.step(-1),
                K::Down => self.step(1),
                K::PageUp => self.step(-(rows.height as isize)),
                K::PageDown => self.step(rows.height as isize),
                K::Home => self.cursor = 0,
                K::End => self.cursor = self.filtered.len().saturating_sub(1),
                K::Char('j') if !self.palette => self.step(1),
                K::Char('k') if !self.palette => self.step(-1),
                K::Char('/') if !self.palette => self.palette = true,
                K::Backspace => {
                    self.query.pop();
                    self.filter()
                }
                K::Char(c)
                    if !c.is_control()
                        && !k.modifiers.intersects(Modifiers::CTRL | Modifiers::ALT)
                        && self.query.len() < 128 =>
                {
                    self.palette = true;
                    self.query.push(c);
                    self.filter();
                }
                _ => {}
            },
            Event::Mouse(m) => match m.kind {
                Mouse::ScrollUp => self.step(-1),
                Mouse::ScrollDown => self.step(1),
                Mouse::Down(MouseButton::Left) | Mouse::Moved => {
                    let click = matches!(m.kind, Mouse::Down(_));
                    if rows.contains(m.x, m.y) && !self.filtered.is_empty() {
                        self.cursor = offset + usize::from(m.y - rows.y);
                        if click {
                            return self.activate();
                        }
                    } else if click {
                        self.close()
                    }
                }
                Mouse::Down(_) => self.close(),
                _ => {}
            },
            Event::Resize { .. } => self.drawn.set(Default::default()),
            _ => {}
        }
        None
    }
    pub fn draw(&self, f: &mut Frame, normal: Style, selected: Style, accent: Style) {
        if !self.is_open() || f.width() == 0 || f.height() == 0 {
            return;
        }
        let preferred = self
            .items
            .iter()
            .map(|(_, l, k)| l.width() + k.width() + 9)
            .max()
            .unwrap_or(0);
        let preferred = preferred
            .max(self.title.width() + 8)
            .clamp(if self.palette { 48 } else { 32 }, 70) as u16;
        // A few columns of underlying text on either side look like part of
        // the action labels in a narrow tile. Use the whole row in that case.
        let w = if f.width() <= 68 || f.width() < preferred + 12 {
            f.width()
        } else {
            preferred
        };
        let h = (self.filtered.len().clamp(1, 15) as u16 + 2).min(f.height());
        let (x, y) = self
            .anchor
            .unwrap_or(((f.width() - w) / 2, (f.height() - h) / 2));
        let (x, y) = (x.min(f.width() - w), y.min(f.height() - h));
        let visible = h.saturating_sub(2);
        let top = (self.cursor + 1).saturating_sub(visible as usize);
        self.drawn
            .set((Rect::new(x, y.saturating_add(1), w, visible), top));
        let mut line = |dy: u16, label: &str, key: &str, style: Style| {
            let ww = w as usize;
            let right = if key.width() + 9 < ww { key } else { "" };
            let text = clipped(label, ww.saturating_sub(right.width() + 3));
            let pad = ww.saturating_sub(text.width() + right.width() + 2);
            let s = format!(" {text}{}{right} ", " ".repeat(pad));
            Paragraph::new(s)
                .style(style)
                .render(Rect::new(x, y + dy, w, 1), f);
        };
        let title = if self.palette {
            format!("⌕  {}▏", self.query)
        } else {
            self.title.clone()
        };
        line(
            0,
            &title,
            if self.palette { &self.title } else { "Esc" },
            accent.bold(),
        );
        for row in 0..visible {
            let i = top + row as usize;
            if let Some(&idx) = self.filtered.get(i) {
                let (_, label, key) = &self.items[idx];
                if i == self.cursor {
                    line(row + 1, &format!("▌ {label}"), key, selected.bold())
                } else {
                    line(row + 1, &format!("  {label}"), key, normal)
                }
            } else {
                line(row + 1, "No matching actions", "", normal)
            }
        }
        if h > 1 {
            let count = if self.filtered.is_empty() {
                String::new()
            } else {
                format!("{}/{}", self.cursor + 1, self.filtered.len())
            };
            line(
                h - 1,
                if self.palette {
                    "↵ Select   Esc Close"
                } else {
                    "/ Filter   ↵ Select"
                },
                &count,
                normal,
            );
        }
    }
}

use std::io;
use std::path::{Path, PathBuf};
#[derive(Clone)]
enum Pick {
    Select(PathBuf),
    Browse(PathBuf),
    New,
}
/// Folder and file browser. History lasts for this process only. Opening a
/// directory never creates it. Creation is a separate, explicitly named action.
#[derive(Default)]
pub struct DirectoryPicker {
    menu: Menu<Pick>,
    dir: PathBuf,
    create: Option<String>,
    extensions: Option<Vec<String>>,
}
thread_local! {
    static RECENT:std::cell::RefCell<Vec<PathBuf>>=const {std::cell::RefCell::new(Vec::new())};
}
impl DirectoryPicker {
    pub fn open(&mut self, dir: &Path) -> io::Result<()> {
        self.extensions = None;
        self.browse(dir)
    }
    pub fn open_files(&mut self, dir: &Path, extensions: &[&str]) -> io::Result<()> {
        self.extensions = Some(extensions.iter().map(|s| s.to_ascii_lowercase()).collect());
        self.browse(dir)
    }
    fn browse(&mut self, dir: &Path) -> io::Result<()> {
        let dir = dir.canonicalize()?;
        let mut names = Vec::new();
        for entry in std::fs::read_dir(&dir)? {
            let Ok(entry) = entry else { continue };
            let Ok(name) = entry.file_name().into_string() else {
                continue;
            };
            let Ok(kind) = entry.file_type() else {
                continue;
            };
            if name.chars().any(char::is_control) {
                continue;
            }
            if kind.is_dir() {
                names.push((Pick::Browse(entry.path()), name, "›".to_owned()))
            } else if kind.is_file()
                && self.extensions.as_ref().is_some_and(|ext| {
                    ext.is_empty()
                        || ext.iter().any(|e| {
                            entry
                                .path()
                                .extension()
                                .is_some_and(|v| v.eq_ignore_ascii_case(e.as_str()))
                        })
                })
            {
                names.push((Pick::Select(entry.path()), name, "File".to_owned()))
            }
        }
        names.sort_unstable_by(|a, b| a.1.cmp(&b.1));
        let mut items = vec![];
        if self.extensions.is_none() {
            items.push((
                Pick::Select(dir.clone()),
                "Use this directory".to_owned(),
                "Enter".to_owned(),
            ));
            items.push((Pick::New, "New folder…".to_owned(), "+".to_owned()));
        }
        if let Some(parent) = dir.parent() {
            items.push((
                Pick::Browse(parent.to_owned()),
                "..".to_owned(),
                "Parent".to_owned(),
            ));
        }
        RECENT.with(|r| {
            for path in r.borrow().iter().filter(|p| **p != dir) {
                items.push((
                    Pick::Browse(path.clone()),
                    path.display().to_string(),
                    "Recent".to_owned(),
                ));
            }
        });
        items.extend(names);
        self.menu.palette(dir.display().to_string(), items);
        self.dir = dir;
        self.create = None;
        Ok(())
    }
    pub fn is_open(&self) -> bool {
        self.menu.is_open() || self.create.is_some()
    }
    pub fn input(&mut self, event: &Event) -> io::Result<Option<PathBuf>> {
        if let Some(name) = self.create.as_mut() {
            if let Event::Key(k) = event {
                if k.kind == KeyEventKind::Release {
                    return Ok(None);
                }
                match k.code {
                    K::Escape => self.browse(&self.dir.clone())?,
                    K::Enter if !matches!(name.trim(), "" | "." | "..") => {
                        let path = self.dir.join(name.trim());
                        std::fs::create_dir(&path)?;
                        self.browse(&path)?;
                    }
                    K::Backspace => {
                        name.pop();
                    }
                    K::Char(c)
                        if !c.is_control() && !matches!(c, '/' | '\\') && name.len() < 255 =>
                    {
                        name.push(c)
                    }
                    _ => {}
                }
            }
        } else if self.menu.is_open()
            && self.menu.query.is_empty()
            && self.extensions.is_none()
            && matches!(event, Event::Key(k) if k.kind == KeyEventKind::Press && k.code == K::Char('+'))
        {
            self.create = Some(String::new());
        } else if let Some(action) = self.menu.input(event) {
            match action {
                Pick::New => self.create = Some(String::new()),
                Pick::Browse(dir) => self.browse(&dir)?,
                Pick::Select(path) => {
                    RECENT.with(|r| {
                        let mut paths = r.borrow_mut();
                        paths.retain(|p| p != &self.dir);
                        paths.insert(0, self.dir.clone());
                        paths.truncate(5)
                    });
                    return Ok(Some(path));
                }
            }
        }
        Ok(None)
    }
    pub fn draw(&self, f: &mut Frame, normal: Style, selected: Style, accent: Style) {
        if let Some(name) = &self.create {
            let mut prompt = Menu::default();
            prompt.open(
                "New folder · Enter creates · Esc cancels",
                vec![((), format!("{name}▏"), String::new())],
                None,
            );
            prompt.draw(f, normal, selected, accent);
        } else {
            self.menu.draw(f, normal, selected, accent)
        }
    }
}

/// Stable multi-selection for lists that can reorder during a refresh.
#[derive(Default, Clone, Debug)]
pub struct Selection {
    pub keys: std::collections::BTreeSet<String>,
    anchor: Option<String>,
}
impl Selection {
    pub fn clear(&mut self) {
        self.keys.clear();
        self.anchor = None;
    }
    pub fn click<'a>(
        &mut self,
        rows: impl Iterator<Item = &'a str>,
        key: &str,
        modifiers: Modifiers,
    ) {
        if modifiers.contains(Modifiers::SHIFT) {
            let list: Vec<_> = rows.collect();
            let from = self
                .anchor
                .as_ref()
                .and_then(|a| list.iter().position(|s| s == a));
            let to = list.iter().position(|&s| s == key);
            if let (Some(a), Some(b)) = (from, to) {
                if !modifiers.contains(Modifiers::CTRL) {
                    self.keys.clear()
                }
                self.keys
                    .extend(list[a.min(b)..=a.max(b)].iter().map(|s| s.to_string()));
                return;
            }
        }
        if modifiers.contains(Modifiers::CTRL) {
            if !self.keys.remove(key) {
                self.keys.insert(key.into());
            }
        } else {
            self.keys.clear();
        }
        self.anchor = Some(key.into());
    }
}
/// Reallocate cells between two adjacent columns, preserving total width.
pub fn resize_columns(widths: (u16, u16), delta: i16, min: (u16, u16)) -> (u16, u16) {
    let total = i32::from(widths.0) + i32::from(widths.1);
    if total < i32::from(min.0) + i32::from(min.1) {
        return widths;
    }
    let left =
        (i32::from(widths.0) + i32::from(delta)).clamp(i32::from(min.0), total - i32::from(min.1));
    (left as u16, (total - left) as u16)
}

/// The active Omarchy theme lives in the user's state directory. Apps can
/// still choose their own light/dark fallbacks and honour NO_COLOR.
pub fn theme_path(state: Option<PathBuf>, home: Option<PathBuf>) -> PathBuf {
    state
        .filter(|p| p.is_absolute())
        .unwrap_or_else(|| home.unwrap_or_default().join(".local/state"))
        .join("omarchy/current/theme/colors.toml")
}
pub fn theme_color(value: &str) -> Option<terminal::PackedRgba> {
    let hex = value.trim().trim_start_matches('#');
    if !hex.is_ascii() {
        return None;
    }
    let head = hex.get(..6)?;
    if !head.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    let n = u32::from_str_radix(head, 16).ok()?;
    Some(terminal::PackedRgba::rgb(
        (n >> 16) as u8,
        (n >> 8) as u8,
        n as u8,
    ))
}
pub fn mix(a: terminal::PackedRgba, b: terminal::PackedRgba, percent: u16) -> terminal::PackedRgba {
    let p = percent.min(100);
    let blend = |a: u8, b: u8| ((u16::from(a) * (100 - p) + u16::from(b) * p) / 100) as u8;
    terminal::PackedRgba::rgb(
        blend(a.r(), b.r()),
        blend(a.g(), b.g()),
        blend(a.b(), b.b()),
    )
}

/// Keep the caller in charge of the message lifetime and retry/undo action.
pub fn notice(message: &str, error: bool, style: Style) -> Paragraph<'static> {
    let mark = if error { "!" } else { "✓" };
    let paragraph = Paragraph::new(format!("{mark} {message}")).style(style);
    #[cfg(feature = "franken")]
    let paragraph = paragraph.wrap(terminal::text::wrap::WrapMode::None);
    paragraph
}
impl<A: Clone> Menu<A> {
    /// Always focus Cancel first. Confirmation is dispatched to the original
    /// caller, including any separate typed or privacy-sensitive checks.
    pub fn confirm(
        &mut self,
        title: impl Into<String>,
        cancel: A,
        accept: A,
        label: impl Into<String>,
    ) {
        self.open(
            title,
            vec![
                (cancel, "Cancel".into(), "Esc".into()),
                (accept, label.into(), String::new()),
            ],
            None,
        );
    }
}
