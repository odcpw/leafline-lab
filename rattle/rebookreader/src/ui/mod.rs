//! A frame is a value, not a terminal session. The host owns raw mode,
//! cursor visibility and the alternate screen. All geometry is in cells.

mod page;
mod panel;

use crate::flow;
use crate::preview::Slot;
use crate::model::{Book, Library, Mode, Screen};
use std::fmt::Write;

// Keep joiners and combining marks. Drop C0 (including ESC), DEL, C1
// (including 8-bit CSI/OSC), line separators and directional overrides.
fn printable(c: char) -> bool {
    !c.is_control()
        && c != '\u{061c}'
        && c != '\u{200e}'
        && c != '\u{200f}'
        && !(c >= '\u{2028}' && c <= '\u{202e}')
        && !(c >= '\u{2066}' && c <= '\u{206f}')
        && c != '\u{feff}'
}

pub fn safe(v: &str) -> String {
    let mut text = String::with_capacity(v.len());
    for c in v.chars() {
        if printable(c) {
            text.push(c);
        }
    }
    text
}

// Leafline's fallback colors and blends. A host that wants monochrome
// can pass theme 3; no environment or desktop access in this module.
struct Palette {
    page: &'static str,
    panel: &'static str,
    selection: &'static str,
    body: &'static str,
    muted: &'static str,
    accent: &'static str,
    rule: &'static str,
}

fn palette(theme: usize) -> Palette {
    match theme {
        0 => Palette {
            page: "\x1b[48;2;17;26;23m",
            panel: "\x1b[48;2;30;38;35m",
            selection: "\x1b[48;2;55;70;57m",
            body: "\x1b[38;2;228;233;220m",
            muted: "\x1b[38;2;160;167;157m",
            accent: "\x1b[38;2;175;210;164m",
            rule: "\x1b[38;2;74;82;76m",
        },
        1 => Palette {
            page: "\x1b[48;2;244;237;218m",
            panel: "\x1b[48;2;232;226;207m",
            selection: "\x1b[48;2;216;200;177m",
            body: "\x1b[38;2;48;46;38m",
            muted: "\x1b[38;2;111;107;96m",
            accent: "\x1b[38;2;128;82;46m",
            rule: "\x1b[38;2;191;185;169m",
        },
        2 => Palette {
            page: "\x1b[48;2;16;23;36m",
            panel: "\x1b[48;2;28;35;48m",
            selection: "\x1b[48;2;46;63;80m",
            body: "\x1b[38;2;220;228;238m",
            muted: "\x1b[38;2;155;162;173m",
            accent: "\x1b[38;2;143;188;220m",
            rule: "\x1b[38;2;71;78;91m",
        },
        _ => Palette {
            page: "",
            panel: "",
            selection: "\x1b[7m",
            body: "",
            muted: "\x1b[2m",
            accent: "",
            rule: "\x1b[2m",
        },
    }
}

#[derive(Clone, Copy)]
enum Paper {
    Page,
    Panel,
    Selection,
}
#[derive(Clone, Copy)]
enum Ink {
    Body,
    Title,
    Muted,
    Key,
    Rule,
}

#[derive(Clone, Copy)]
struct Line {
    x: usize,
    y: usize,
    width: usize,
    paper: Paper,
}

impl Line {
    fn take(self, width: usize) -> Line {
        Line {
            width: width.min(self.width),
            ..self
        }
    }

    fn skip(self, n: usize) -> Line {
        let cells = n.min(self.width);
        Line {
            x: self.x + cells,
            width: self.width - cells,
            ..self
        }
    }

    fn inset(self, n: usize) -> Line {
        self.skip(n).take(self.width.saturating_sub(n * 2))
    }
}

struct Frame {
    plate: Option<Slot>,
    colors: Palette,
    out: String,
}

impl Frame {
    fn at(&mut self, line: Line) {
        let _ = write!(self.out, "\x1b[{};{}H", line.y + 1, line.x + 1);
    }

    fn style(&mut self, paper: Paper, ink: Ink) {
        self.out.push_str("\x1b[0m");
        self.out.push_str(match paper {
            Paper::Page => self.colors.page,
            Paper::Panel => self.colors.panel,
            Paper::Selection => self.colors.selection,
        });
        self.out.push_str(match ink {
            Ink::Body | Ink::Title => self.colors.body,
            Ink::Muted => self.colors.muted,
            Ink::Key => self.colors.accent,
            Ink::Rule => self.colors.rule,
        });
        if let Ink::Title | Ink::Key = ink {
            self.out.push_str("\x1b[1m");
        }
    }

    fn fill(&mut self, line: Line) {
        self.at(line);
        self.style(line.paper, Ink::Body);
        for _ in 0..line.width {
            self.out.push(' ');
        }
    }

    fn rule(&mut self, line: Line) {
        self.at(line);
        self.style(line.paper, Ink::Rule);
        for _ in 0..line.width {
            self.out.push('─');
        }
    }

    fn label(&mut self, line: Line, ink: Ink, text: &str) {
        if line.width == 0 || text.is_empty() {
            return;
        }
        let clean = safe(text);
        self.at(line);
        self.style(line.paper, ink);
        if flow::cells(&clean) <= line.width {
            self.out.push_str(&clean);
        } else {
            self.out.push_str(&flow::clip(&clean, line.width));
        }
    }

    // Reserve a natural-width badge at the right edge, without squeezing
    // the primary caption out of a narrow tile.
    fn badge(&mut self, line: Line, ink: Ink, text: &str, keep: usize) -> Line {
        let width = flow::cells(text);
        if width == 0 || width + 2 + keep > line.width {
            return line;
        }
        let n = line.width - width;
        self.label(line.skip(n), ink, text);
        line.take(n - 2)
    }
}

fn window(index: usize, count: usize, capacity: usize) -> usize {
    index
        .saturating_sub(capacity / 2)
        .min(count.saturating_sub(capacity))
}

pub fn render(s: &Screen, lib: &Library, idx: usize, book: &Book) -> (String, Option<Slot>) {
    let mut f = Frame {
        plate: None,
        colors: palette(lib.settings.theme),
        out: String::from("\x1b[H"),
    };
    f.style(Paper::Page, Ink::Body);
    f.out.push_str("\x1b[J");
    if s.width < 24 || s.height < 8 {
        if s.height > 0 {
            let row = Line {
                x: 0,
                y: 0,
                width: s.width,
                paper: Paper::Page,
            };
            f.label(row, Ink::Key, "Leafline");
            if s.height > 2 {
                f.label(Line { y: 2, ..row }, Ink::Body, "Enlarge this tile");
            }
        }
    } else if s.mode == Mode::Read || s.mode == Mode::Cover {
        page::draw(&mut f, s, lib, idx, book);
    } else {
        panel::draw(&mut f, s, book, lib);
    }
    f.out.push_str("\x1b[0m");
    (f.out, f.plate)
}
