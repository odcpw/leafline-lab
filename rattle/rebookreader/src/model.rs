pub use rattlesuite::model::{Block, Book, Mark, Position, Settings};

#[derive(Clone, Default)]
pub struct Entry {
    pub path: String,
    pub title: String,
    pub author: String,
    pub fingerprint: String,
    pub pos: Position,
    pub percent: u8,
    pub hidden: bool,
    pub bookmarks: Vec<Mark>,
    pub annotations: Vec<Mark>,
}
#[derive(Default)]
pub struct Library {
    pub settings: Settings,
    pub entries: Vec<Entry>,
    pub last: String,
    pub watched: Vec<String>,
}

// The host performs file operations, UI consumes only this model and structured actions.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Read,
    Help,
    Contents,
    Search,
    Shelf,
    Bookmarks,
    Annotations,
    Note,
    Open,
    Browse,
    Settings,
    Commands,
    AllSearch,
    Cover,
}
pub struct Screen {
    pub mode: Mode,
    pub pos: Position,
    pub history: Vec<Position>,
    pub query: String,
    pub folder: String,
    pub items: Vec<Mark>,
    pub selected: usize,
    pub message: String,
    pub last_find: String,
    pub width: usize,
    pub height: usize,
    pub collection: usize,
    pub confirm_hide: String,
    pub selection: Option<Mark>,
    pub matches: Vec<Position>,
    pub match_idx: usize,
    pub from_shelf: bool,
    pub graphics: bool,
}
impl Screen {
    pub fn new(pos: Position, width: usize, height: usize) -> Self {
        Screen {
            mode: Mode::Read,
            pos,
            history: Vec::new(),
            query: String::new(),
            folder: String::new(),
            items: Vec::new(),
            selected: 0,
            message: String::new(),
            last_find: String::new(),
            width,
            height,
            collection: 0,
            confirm_hide: String::new(),
            selection: None,
            matches: Vec::new(),
            match_idx: 0,
            from_shelf: false,
            graphics: false,
        }
    }
    // Same body rectangle as Leafline; keys, progress and rendering must agree.
    pub fn sidebar(&self, options: &Settings) -> usize {
        if !options.focus && self.width >= 98 && self.height >= 19 {
            (self.width / 4).clamp(26, 35)
        } else {
            0
        }
    }
    pub fn cols(&self, options: &Settings) -> usize {
        let available = self.width.saturating_sub(self.sidebar(options));
        let margin = options.margin.min(available.saturating_sub(22) / 2);
        options.width.min(available - 2 * margin).max(2)
    }
    pub fn top(&self, options: &Settings) -> usize {
        let strip = if options.focus {
            0
        } else if self.height >= 17 {
            3
        } else {
            1
        };
        strip + if self.height >= 21 { 5 } else { 3 }
    }
    pub fn graphics_height(&self, options: &Settings) -> usize {
        if self.graphics { self.rows(options) } else { 0 }
    }
    pub fn cover_rows(&self, options: &Settings) -> usize {
        if self.graphics && self.sidebar(options) > 0 {
            if self.height >= 26 { 8 } else { self.height.saturating_sub(18).min(5) }
        } else {
            0
        }
    }
    pub fn rows(&self, options: &Settings) -> usize {
        self.height.saturating_sub(2 + self.top(options)).max(1)
    }
}
pub enum Action {
    Continue,
    Quit,
    Open(String),
    Browse(String),
    Watch,
    Rescan,
    Jump(String, Position),
    Cover,
    Illustration(usize),
    AllSearch(String),
}
