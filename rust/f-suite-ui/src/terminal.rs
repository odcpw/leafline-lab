//! Linux terminal adapter for the general and RSuite builds. The reader
//! supplies one row of styled text at a time, positioned in terminal cells.
//! Crossterm owns input decoding, raw mode, mouse, focus and bracketed paste.
#[cfg(not(feature = "rsuite"))]
use crossterm::queue;
use crossterm::{cursor, event as ct, execute, style as cs, terminal as tty};
use std::{
    borrow::Cow,
    collections::HashMap,
    io::{self, Write},
    sync::{mpsc, Arc},
    thread,
};
use unicode_segmentation::UnicodeSegmentation;
use unicode_width::UnicodeWidthStr;

pub use ct::{KeyEventKind, MouseButton, MouseEventKind};
#[derive(Clone, Copy, Debug)]
pub struct Modifiers(ct::KeyModifiers);
impl Modifiers {
    pub const CTRL: Self = Self(ct::KeyModifiers::CONTROL);
    pub const SHIFT: Self = Self(ct::KeyModifiers::SHIFT);
    pub const ALT: Self = Self(ct::KeyModifiers::ALT);
    pub fn empty() -> Self {
        Self(ct::KeyModifiers::empty())
    }
    pub fn is_empty(self) -> bool {
        self.0.is_empty()
    }
    pub fn intersects(self, other: Self) -> bool {
        self.0.intersects(other.0)
    }
    pub fn contains(self, other: Self) -> bool {
        self.0.contains(other.0)
    }
}
impl std::ops::BitOr for Modifiers {
    type Output = Self;
    fn bitor(self, rhs: Self) -> Self {
        Self(self.0 | rhs.0)
    }
}
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum KeyCode {
    Char(char),
    F(u8),
    Escape,
    Enter,
    Tab,
    BackTab,
    Home,
    End,
    Up,
    Down,
    Left,
    Right,
    PageDown,
    PageUp,
    Backspace,
    Delete,
}
#[derive(Clone, Copy, Debug)]
pub struct KeyEvent {
    pub code: KeyCode,
    pub modifiers: Modifiers,
    pub kind: KeyEventKind,
}
impl KeyEvent {
    pub fn new(code: KeyCode) -> Self {
        Self {
            code,
            modifiers: Modifiers::empty(),
            kind: KeyEventKind::Press,
        }
    }
    pub fn ctrl(&self) -> bool {
        self.modifiers.contains(Modifiers::CTRL)
    }
    pub fn alt(&self) -> bool {
        self.modifiers.contains(Modifiers::ALT)
    }
}
pub struct MouseEvent {
    pub kind: MouseEventKind,
    pub x: u16,
    pub y: u16,
    pub modifiers: Modifiers,
}
pub struct Paste {
    pub text: String,
}
pub enum Event {
    Disconnected,
    Key(KeyEvent),
    Mouse(MouseEvent),
    Paste(Paste),
    Focus(bool),
    Resize { width: u16, height: u16 },
}
fn translate(event: ct::Event) -> Option<Event> {
    use ct::KeyCode as K;
    use KeyCode::*;
    Some(match event {
        ct::Event::Key(k) => Event::Key(KeyEvent {
            code: match k.code {
                K::Char(c) => Char(c),
                K::F(i) => F(i),
                K::Esc => Escape,
                K::Tab => Tab,
                K::BackTab => BackTab,
                K::Home => Home,
                K::End => End,
                K::Enter => Enter,
                K::Up => Up,
                K::Down => Down,
                K::Left => Left,
                K::Right => Right,
                K::PageDown => PageDown,
                K::PageUp => PageUp,
                K::Backspace => Backspace,
                K::Delete => Delete,
                _ => return None,
            },
            kind: k.kind,
            modifiers: Modifiers(k.modifiers),
        }),
        ct::Event::Paste(text) => Event::Paste(Paste { text }),
        ct::Event::FocusGained => Event::Focus(true),
        ct::Event::FocusLost => Event::Focus(false),
        ct::Event::Resize(width, height) => Event::Resize { width, height },
        ct::Event::Mouse(m) => Event::Mouse(MouseEvent {
            kind: m.kind,
            x: m.column,
            y: m.row,
            modifiers: Modifiers(m.modifiers),
        }),
    })
}

pub mod layout {
    #[derive(Default, Clone, Copy, Debug)]
    pub struct Rect {
        pub x: u16,
        pub y: u16,
        pub width: u16,
        pub height: u16,
    }
    impl Rect {
        pub fn new(x: u16, y: u16, width: u16, height: u16) -> Self {
            Self {
                x,
                y,
                width,
                height,
            }
        }
        pub fn contains(&self, x: u16, y: u16) -> bool {
            x >= self.x && y >= self.y && x - self.x < self.width && y - self.y < self.height
        }
    }
}
use layout::Rect;

#[derive(Clone, Copy, Debug, Eq, PartialEq, Default)]
pub struct PackedRgba(u32);
impl PackedRgba {
    pub const TRANSPARENT: Self = Self(0);
    pub fn rgb(r: u8, g: u8, b: u8) -> Self {
        Self(u32::from_be_bytes([255, r, g, b]))
    }
    pub fn r(self) -> u8 {
        (self.0 >> 16) as u8
    }
    pub fn g(self) -> u8 {
        (self.0 >> 8) as u8
    }
    pub fn b(self) -> u8 {
        self.0 as u8
    }
    #[cfg(not(feature = "rsuite"))]
    fn color(self) -> cs::Color {
        cs::Color::Rgb {
            r: self.r(),
            g: self.g(),
            b: self.b(),
        }
    }
}
#[derive(Default, Clone, Copy, Eq, PartialEq)]
pub struct Style {
    fg: PackedRgba,
    bg: PackedRgba,
    flags: u8,
}
impl Style {
    pub fn new() -> Self {
        Self::default()
    }
    pub fn fg(mut self, c: PackedRgba) -> Self {
        self.fg = c;
        self
    }
    pub fn bg(mut self, c: PackedRgba) -> Self {
        self.bg = c;
        self
    }
    pub fn bold(mut self) -> Self {
        self.flags |= 1;
        self
    }
    pub fn italic(mut self) -> Self {
        self.flags |= 2;
        self
    }
    pub fn underline(mut self) -> Self {
        self.flags |= 4;
        self
    }
    pub fn reverse(mut self) -> Self {
        self.flags |= 8;
        self
    }
    #[cfg(feature = "rsuite")]
    fn write(&self, out: &mut Vec<u8>) -> io::Result<()> {
        rsuite::terminal::style(out, self.fg.0, self.bg.0, self.flags);
        Ok(())
    }

    #[cfg(not(feature = "rsuite"))]
    fn write(&self, out: &mut Vec<u8>) -> io::Result<()> {
        queue!(out, cs::SetAttribute(cs::Attribute::Reset))?;
        if self.fg.0 != 0 {
            queue!(out, cs::SetForegroundColor(self.fg.color()))?;
        }
        if self.bg.0 != 0 {
            queue!(out, cs::SetBackgroundColor(self.bg.color()))?;
        }
        for (i, a) in [
            cs::Attribute::Bold,
            cs::Attribute::Italic,
            cs::Attribute::Underlined,
            cs::Attribute::Reverse,
        ]
        .into_iter()
        .enumerate()
        {
            if self.flags & (1 << i) != 0 {
                queue!(out, cs::SetAttribute(a))?;
            }
        }
        Ok(())
    }
}

pub mod render {
    pub mod cell {
        use super::super::{Arc, PackedRgba, Style};
        #[derive(Clone, Eq, PartialEq)]
        pub enum CellContent {
            Char(char),
            Cluster(Arc<str>),
            Tail,
        }
        impl CellContent {
            pub fn from_grapheme(text: Arc<str>) -> Self {
                Self::Cluster(text)
            }
        }
        #[derive(Clone, Eq, PartialEq)]
        pub struct Cell {
            pub(crate) content: CellContent,
            pub(crate) style: Style,
        }
        impl Cell {
            pub fn new(content: CellContent) -> Self {
                Self {
                    content,
                    style: Style::new(),
                }
            }
            pub fn from_char(c: char) -> Self {
                Self::new(CellContent::Char(c))
            }
            pub fn with_bg(mut self, c: PackedRgba) -> Self {
                self.style.bg = c;
                self
            }
            pub fn with_fg(mut self, c: PackedRgba) -> Self {
                self.style.fg = c;
                self
            }
        }
    }
}
use render::cell::{Cell, CellContent};

fn clear_crossing(row: &mut [Cell], at: usize) {
    if at >= row.len() || !matches!(row[at].content, CellContent::Tail) {
        return;
    }
    let mut head = at;
    while head > 0 && matches!(row[head].content, CellContent::Tail) {
        head -= 1;
    }
    row[head].content = CellContent::Char(' ');
    for cell in &mut row[head + 1..] {
        if !matches!(cell.content, CellContent::Tail) {
            break;
        }
        cell.content = CellContent::Char(' ');
    }
}

pub struct Buffer {
    width: usize,
    height: usize,
    cells: Vec<Cell>,
}
impl Buffer {
    fn new(w: u16, h: u16) -> io::Result<Self> {
        let (width, height) = (usize::from(w), usize::from(h));
        if width == 0 || height == 0 || width * height > 2_000_000 {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "unsupported terminal dimensions",
            ));
        }
        Ok(Self {
            width,
            height,
            cells: vec![Cell::from_char(' '); width * height],
        })
    }
    pub fn fill(&mut self, r: Rect, c: Cell) {
        let x = usize::from(r.x).min(self.width);
        let end = (x + usize::from(r.width)).min(self.width);
        for row in self
            .cells
            .chunks_exact_mut(self.width)
            .skip(r.y.into())
            .take(r.height.into())
        {
            if x < end {
                clear_crossing(row, x);
                clear_crossing(row, end);
                row[x..end].fill(c.clone());
            }
        }
    }
    pub fn set(&mut self, x: u16, y: u16, c: Cell) {
        let (x, y) = (usize::from(x), usize::from(y));
        if x < self.width && y < self.height {
            self.cells[y * self.width + x] = c;
        }
    }
    fn flush(&self, prev: Option<&Self>, out: &mut Vec<u8>) -> io::Result<()> {
        out.clear();
        let mut current = None;
        for (y, row) in self.cells.chunks_exact(self.width).enumerate() {
            let old = prev.map(|b| &b.cells[y * self.width..(y + 1) * self.width]);
            if Some(row) == old {
                continue;
            }
            // Always repaint complete grapheme cells, even when a previous
            // double-width character overlapped the changed column.
            let mut left = 0;
            let mut right = self.width;
            if let Some(before) = old {
                while left < right && row[left] == before[left] {
                    left += 1
                }
                while right > left && row[right - 1] == before[right - 1] {
                    right -= 1
                }
                while left > 0 && left < row.len() && matches!(row[left].content, CellContent::Tail)
                {
                    left -= 1
                }
            }
            #[cfg(feature = "rsuite")]
            rsuite::terminal::move_to(out, left as u16, y as u16);
            #[cfg(not(feature = "rsuite"))]
            queue!(out, cursor::MoveTo(left as u16, y as u16))?;
            for cell in &row[left..right] {
                if matches!(cell.content, CellContent::Tail) {
                    continue;
                }
                if current != Some(cell.style) {
                    cell.style.write(out)?;
                    current = Some(cell.style);
                }
                match &cell.content {
                    CellContent::Char(c) => {
                        out.extend_from_slice(c.encode_utf8(&mut [0; 4]).as_bytes())
                    }
                    CellContent::Cluster(g) => out.extend_from_slice(g.as_bytes()),
                    CellContent::Tail => (),
                }
            }
        }
        if !out.is_empty() {
            let mut stdout = io::stdout().lock();
            stdout.write_all(out)?;
            stdout.flush()?;
        }
        Ok(())
    }
}
pub struct Frame {
    pub buffer: Buffer,
}
impl Frame {
    pub fn area(&self) -> Rect {
        Rect::new(0, 0, self.width(), self.height())
    }
    pub fn width(&self) -> u16 {
        self.buffer.width as u16
    }
    pub fn height(&self) -> u16 {
        self.buffer.height as u16
    }
    pub fn intern_with_width(&mut self, s: &str, _width: u8) -> Arc<str> {
        Arc::from(s)
    }
}
pub mod text {
    use super::{Cow, Style};
    pub struct Span<'a> {
        pub(crate) text: Cow<'a, str>,
        pub(crate) style: Style,
    }
    impl<'a> Span<'a> {
        pub fn styled(text: &'a str, style: Style) -> Self {
            Self {
                text: Cow::Borrowed(text),
                style,
            }
        }
    }
    pub struct Line<'a>(pub(crate) Vec<Span<'a>>);
    impl<'a> Line<'a> {
        pub fn from_spans(spans: Vec<Span<'a>>) -> Self {
            Self(spans)
        }
    }
    pub struct Text<'a>(pub(crate) Vec<Line<'a>>);
    impl<'a> Text<'a> {
        pub fn from_lines(lines: impl IntoIterator<Item = Line<'a>>) -> Self {
            Self(lines.into_iter().collect())
        }
    }
    impl<'a> From<&'a str> for Text<'a> {
        fn from(s: &'a str) -> Self {
            Self(vec![Line(vec![Span::styled(s, Style::new())])])
        }
    }
    impl From<String> for Text<'static> {
        fn from(s: String) -> Self {
            Self(vec![Line(vec![Span {
                text: Cow::Owned(s),
                style: Style::new(),
            }])])
        }
    }
}
pub trait Widget {
    fn render(self, r: Rect, frame: &mut Frame);
}
pub mod widgets {
    pub mod paragraph {
        use super::super::*;
        pub struct Paragraph<'a> {
            text: text::Text<'a>,
            style: Option<Style>,
        }
        impl<'a> Paragraph<'a> {
            pub fn new(s: impl Into<text::Text<'a>>) -> Self {
                Self {
                    text: s.into(),
                    style: None,
                }
            }
            pub fn style(mut self, style: Style) -> Self {
                self.style = Some(style);
                self
            }
        }
        impl Widget for Paragraph<'_> {
            fn render(self, r: Rect, frame: &mut Frame) {
                let width = frame.buffer.width;
                let right = (usize::from(r.x) + usize::from(r.width)).min(width);
                for (i, line) in self.text.0.into_iter().take(r.height.into()).enumerate() {
                    let y = usize::from(r.y) + i;
                    if y >= frame.buffer.height {
                        break;
                    }
                    let row = &mut frame.buffer.cells[y * width..(y + 1) * width];
                    let mut x = usize::from(r.x);
                    if x >= right {
                        continue;
                    }
                    clear_crossing(row, x);
                    'spans: for span in line.0 {
                        let style = self.style.unwrap_or(span.style);
                        if span.text.is_ascii() {
                            for b in span.text.bytes().filter(|b| !b.is_ascii_control()) {
                                if x >= right {
                                    break 'spans;
                                }
                                let mut st = style;
                                if st.bg == PackedRgba::TRANSPARENT {
                                    st.bg = row[x].style.bg;
                                }
                                row[x] = Cell {
                                    content: CellContent::Char(char::from(b)),
                                    style: st,
                                };
                                x += 1;
                            }
                            continue;
                        }
                        for g in span.text.graphemes(true) {
                            let mut chars = g.chars();
                            let Some(c) = chars.next() else { continue };
                            if c.is_control() {
                                continue;
                            }
                            let n = g.width();
                            if n == 0 {
                                continue;
                            }
                            if x + n > right {
                                break 'spans;
                            }
                            let mut style = style;
                            if style.bg == PackedRgba::TRANSPARENT {
                                style.bg = row[x].style.bg;
                            }
                            let content = if chars.next().is_some() {
                                CellContent::Cluster(Arc::from(g))
                            } else {
                                CellContent::Char(c)
                            };
                            row[x] = Cell { content, style };
                            for tail in &mut row[x + 1..x + n] {
                                *tail = Cell {
                                    content: CellContent::Tail,
                                    style,
                                };
                            }
                            x += n;
                        }
                    }
                    while x < row.len() && matches!(row[x].content, CellContent::Tail) {
                        row[x].content = CellContent::Char(' ');
                        x += 1;
                    }
                }
            }
        }
    }
}

pub mod runtime {
    pub mod subscription {
        use std::{
            sync::{mpsc::Sender, Arc, Condvar, Mutex},
            time::Duration,
        };
        #[derive(Default, Clone)]
        pub struct StopSignal(Arc<(Mutex<bool>, Condvar)>);
        impl StopSignal {
            pub fn wait_timeout(&self, time: Duration) -> bool {
                let (guard, _) = self
                    .0
                     .1
                    .wait_timeout_while(self.0 .0.lock().unwrap(), time, |v| !*v)
                    .unwrap();
                *guard
            }
            pub fn is_stopped(&self) -> bool {
                *self.0 .0.lock().unwrap()
            }
            pub(crate) fn stop(&self) {
                *self.0 .0.lock().unwrap() = true;
                self.0 .1.notify_all()
            }
        }
        pub trait Subscription<M>: Send + 'static {
            fn run(&self, sender: Sender<M>, stop: StopSignal);
            fn id(&self) -> u64;
        }
    }
}
use runtime::subscription::{StopSignal, Subscription};

pub enum Cmd<M> {
    None,
    Quit,
    Task(Box<dyn FnOnce() -> M + Send>),
}
impl<M> Cmd<M> {
    pub fn none() -> Self {
        Self::None
    }
    pub fn quit() -> Self {
        Self::Quit
    }
    pub fn task(f: impl FnOnce() -> M + Send + 'static) -> Self {
        Self::Task(Box::new(f))
    }
}
pub trait Model {
    type Message: From<Event> + Send + 'static;
    fn init(&mut self) -> Cmd<Self::Message>;
    fn update(&mut self, msg: Self::Message) -> Cmd<Self::Message>;
    fn view(&self, f: &mut Frame);
    fn subscriptions(&self) -> Vec<Box<dyn Subscription<Self::Message>>>;
}

#[derive(Default)]
struct Watchers(HashMap<u64, StopSignal>);
impl Watchers {
    fn refresh<M: Send + 'static>(
        &mut self,
        watchers: Vec<Box<dyn Subscription<M>>>,
        tx: &mpsc::Sender<M>,
    ) -> io::Result<()> {
        self.0.retain(|id, stop| {
            if watchers.iter().any(|w| w.id() == *id) {
                true
            } else {
                stop.stop();
                false
            }
        });
        for w in watchers {
            if let std::collections::hash_map::Entry::Vacant(entry) = self.0.entry(w.id()) {
                let stop = entry.insert(StopSignal::default()).clone();
                let sender = tx.clone();
                thread::Builder::new().spawn(move || w.run(sender, stop))?;
            }
        }
        Ok(())
    }
}
impl Drop for Watchers {
    fn drop(&mut self) {
        for stop in self.0.values() {
            stop.stop()
        }
    }
}
struct Session {
    mouse: bool,
}
impl Drop for Session {
    fn drop(&mut self) {
        let mut out = io::stdout();
        if self.mouse {
            let _ = execute!(out, ct::DisableMouseCapture);
        }
        let _ = execute!(
            out,
            cs::ResetColor,
            cs::SetAttribute(cs::Attribute::Reset),
            ct::DisableFocusChange,
            ct::DisableBracketedPaste,
            cursor::Show,
            tty::LeaveAlternateScreen
        );
        let _ = tty::disable_raw_mode();
    }
}

pub struct App<A> {
    model: A,
    mouse: bool,
}
impl<A: Model> App<A> {
    pub fn fullscreen(model: A) -> Self {
        Self {
            model,
            mouse: false,
        }
    }
    pub fn with_mouse(mut self) -> Self {
        self.mouse = true;
        self
    }
    pub fn run(mut self) -> io::Result<()> {
        tty::enable_raw_mode()?;
        let _session = Session { mouse: self.mouse };
        execute!(
            io::stdout(),
            tty::EnterAlternateScreen,
            cursor::Hide,
            ct::EnableBracketedPaste,
            ct::EnableFocusChange
        )?;
        if self.mouse {
            execute!(io::stdout(), ct::EnableMouseCapture)?;
        }
        let (sender, rx) = mpsc::channel();
        // Terminal input and worker completions wake the same blocking receive.
        // Crossterm's reader thread ends on EOF or when the process exits.
        let tx = sender.clone();
        let (failed, errors) = mpsc::sync_channel(1);
        thread::Builder::new().spawn(move || loop {
            let event = match ct::read() {
                Ok(event) => event,
                Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
                Err(e) => {
                    let _ = failed.send(e);
                    let _ = tx.send(A::Message::from(Event::Disconnected));
                    break;
                }
            };
            if let Some(event) = translate(event) {
                if tx.send(A::Message::from(event)).is_err() {
                    break;
                }
            }
        })?;
        let mut cmd = self.model.init();
        let mut watchers = Watchers::default();
        let mut previous = None;
        let mut output = Vec::new();
        let (mut width, mut height) = tty::size()?;
        let mut frame = Frame {
            buffer: Buffer::new(width, height)?,
        };
        loop {
            match cmd {
                Cmd::None => (),
                Cmd::Quit => break,
                Cmd::Task(task) => {
                    let tx = sender.clone();
                    thread::Builder::new().spawn(move || {
                        let _ = tx.send(task());
                    })?;
                }
            }
            let size = tty::size()?;
            if size != (width, height) {
                (width, height) = size;
                previous = None;
                frame.buffer = Buffer::new(width, height)?;
            }
            self.model.view(&mut frame);
            frame.buffer.flush(previous.as_ref(), &mut output)?;
            let spare = match previous.take() {
                Some(b) => b,
                None => Buffer::new(width, height)?,
            };
            previous = Some(std::mem::replace(&mut frame.buffer, spare));
            watchers.refresh(self.model.subscriptions(), &sender)?;
            let Ok(msg) = rx.recv() else { break };
            if let Ok(error) = errors.try_recv() {
                return Err(error);
            }
            cmd = self.model.update(msg);
        }
        Ok(())
    }
}
