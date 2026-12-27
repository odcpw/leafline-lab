//! Kitty graphics. Transfer only PNG data, never a path or book-supplied code.
//! Keep one plate in the terminal and reposition it on preview or resize.
use crate::catalog::{self, OpenBook};
use crate::model::Screen;
use crate::art;
use std::env;
use std::fmt::Write;

const CLEAR: &str = "\x1b_Ga=d,d=I,i=3819,q=2;\x1b\\";
pub const RESET: &str = "\x1b_Ga=d,d=I,i=3819,q=2;\x1b\\\x1b_Ga=d,d=I,i=3820,q=2;\x1b\\";

pub fn supported() -> bool {
    let term = env::var("TERM").unwrap_or_default();
    if env::var_os("TMUX").is_some() || env::var_os("STY").is_some()
        || env::var_os("ZELLIJ").is_some() || !env::var("NO_COLOR").unwrap_or_default().is_empty()
        || term == "dumb" || term.starts_with("screen") || term.starts_with("tmux")
    {
        return false;
    }
    let program = env::var("TERM_PROGRAM").unwrap_or_default();
    term == "xterm-kitty" || term == "xterm-ghostty" || program == "kitty" || program == "ghostty"
}

pub struct Slot {
    pub index: Option<usize>,
    pub inline: bool,
    pub left: usize,
    pub top: usize,
    pub cols: usize,
    pub rows: usize,
}

impl Slot {
    pub fn preview(screen: &Screen, index: Option<usize>) -> Slot {
        Slot {
            index,
            inline: false,
            left: 4,
            top: 3,
            cols: screen.width - 8,
            rows: screen.height - 6,
        }
    }
}

fn encode(bytes: &[u8], out: &mut String) {
    let abc = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    for triple in bytes.chunks(3) {
        let a = triple[0] as usize;
        let b = if triple.len() > 1 { triple[1] as usize } else { 0 };
        let c = if triple.len() > 2 { triple[2] as usize } else { 0 };
        out.push(abc[a >> 2] as char);
        out.push(abc[((a & 3) << 4) | (b >> 4)] as char);
        out.push(if triple.len() > 1 {
            abc[((b & 15) << 2) | (c >> 6)] as char
        } else {
            '='
        });
        out.push(if triple.len() > 2 { abc[c & 63] as char } else { '=' });
    }
}

fn transfer(bytes: &[u8], text: &mut String, id: usize) {
    // A 3072-byte chunk is exactly 4096 base64 characters. Only the final
    // chunk may carry padding. q=2 suppresses success and error replies.
    text.reserve(bytes.len() * 4 / 3 + 32 * (bytes.len() / 3072 + 1));
    let _ = write!(text, "\x1b_Ga=t,f=100,t=d,i={id},q=2,");
    let mut offset = 0;
    while offset < bytes.len() {
        let end = (offset + 3072).min(bytes.len());
        if offset > 0 {
            text.push_str("\x1b_Gq=2,");
        }
        if end < bytes.len() {
            text.push_str("m=1;");
        } else {
            text.push_str("m=0;");
        }
        encode(&bytes[offset..end], text);
        text.push_str("\x1b\\");
        offset = end;
    }
}

#[derive(Default)]
pub struct Plate {
    member: String,
    w: usize,
    h: usize,
    pub active: bool,
    pub pending: Option<art::Picture>,
}

impl Plate {
    pub fn place(
        &mut self,
        opened: &OpenBook,
        screen: &Screen,
        slot: Slot,
        text: &mut String,
        rail: bool,
    ) -> Result<(), String> {
        let id = if rail { 3820usize } else { 3819usize };
        let b = &opened.book;
        let mut member = b.cover.as_str();
        if let Some(index) = slot.index {
            let ch = &b.chapters[screen.pos.chapter];
            let Some(image) = ch.images.get(index) else {
                return Err("No illustration here".to_string());
            };
            member = &image.path;
        }
        if !self.active || self.member != member {
            let (w, h, bytes) = if let Some(prepared) = self.pending.take() {
                prepared
            } else {
                let data = catalog::cover_bytes(opened, member)?;
                if rail {
                    art::covers(&data, false, true)?.1.ok_or("No cover".to_string())?
                } else {
                    art::plate(&data)?
                }
            };
            self.w = w;
            self.h = h;
            self.member = member.to_string();
            if self.active {
                text.push_str(CLEAR);
            }
            transfer(&bytes, text, id);
            self.active = true;
        }
        // Typical terminal cells are twice as tall as wide. Scale the
        // placement, never the payload, to fit the reserved rows.
        let (w, h) = (self.w * 2, self.h);
        let max_cols = slot.cols.min(MARKS.len());
        let mut max_rows = slot.rows.min(MARKS.len());
        if slot.inline {
            // Limit small ornaments to about 10 x 20 source pixels per cell.
            let native = max_cols.min((self.w + 9) / 10);
            max_rows = max_rows.min((native * h + w - 1) / w);
        }
        let (cols, rows) = if max_cols * h <= max_rows * w {
            (max_cols, ((max_cols * h + w / 2) / w).max(1))
        } else {
            (((max_rows * w + h / 2) / h).max(1), max_rows)
        };
        let x = slot.left + (slot.cols - cols) / 2 + 1;
        let y = slot.top + (slot.rows - rows) / 2 + 1;
        let _ = write!(text, "\x1b_Ga=p,U=1,i={id},p=1,c={cols},r={rows},q=2;\x1b\\");
        // Encode the image number in the foreground color.
        let _ = write!(text, "\x1b[38;2;0;14;{}m", id & 255);
        for row in 0..rows {
            let _ = write!(text, "\x1b[{};{}H", y + row, x);
            for col in 0..cols {
                text.push('\u{10eeee}');
                text.push(MARKS[row]);
                text.push(MARKS[col]);
            }
        }
        text.push_str("\x1b[0m");
        Ok(())
    }
}

// First 128 row and column marks from the Kitty graphics protocol.
// https://sw.kovidgoyal.net/kitty/graphics-protocol/#unicode-placeholders
const MARKS: [char; 128] = [
    '\u{305}', '\u{30d}', '\u{30e}', '\u{310}', '\u{312}', '\u{33d}', '\u{33e}', '\u{33f}',
    '\u{346}', '\u{34a}', '\u{34b}', '\u{34c}', '\u{350}', '\u{351}', '\u{352}', '\u{357}',
    '\u{35b}', '\u{363}', '\u{364}', '\u{365}', '\u{366}', '\u{367}', '\u{368}', '\u{369}',
    '\u{36a}', '\u{36b}', '\u{36c}', '\u{36d}', '\u{36e}', '\u{36f}', '\u{483}', '\u{484}',
    '\u{485}', '\u{486}', '\u{487}', '\u{592}', '\u{593}', '\u{594}', '\u{595}', '\u{597}',
    '\u{598}', '\u{599}', '\u{59c}', '\u{59d}', '\u{59e}', '\u{59f}', '\u{5a0}', '\u{5a1}',
    '\u{5a8}', '\u{5a9}', '\u{5ab}', '\u{5ac}', '\u{5af}', '\u{5c4}', '\u{610}', '\u{611}',
    '\u{612}', '\u{613}', '\u{614}', '\u{615}', '\u{616}', '\u{617}', '\u{657}', '\u{658}',
    '\u{659}', '\u{65a}', '\u{65b}', '\u{65d}', '\u{65e}', '\u{6d6}', '\u{6d7}', '\u{6d8}',
    '\u{6d9}', '\u{6da}', '\u{6db}', '\u{6dc}', '\u{6df}', '\u{6e0}', '\u{6e1}', '\u{6e2}',
    '\u{6e4}', '\u{6e7}', '\u{6e8}', '\u{6eb}', '\u{6ec}', '\u{730}', '\u{732}', '\u{733}',
    '\u{735}', '\u{736}', '\u{73a}', '\u{73d}', '\u{73f}', '\u{740}', '\u{741}', '\u{743}',
    '\u{745}', '\u{747}', '\u{749}', '\u{74a}', '\u{7eb}', '\u{7ec}', '\u{7ed}', '\u{7ee}',
    '\u{7ef}', '\u{7f0}', '\u{7f1}', '\u{7f3}', '\u{816}', '\u{817}', '\u{818}', '\u{819}',
    '\u{81b}', '\u{81c}', '\u{81d}', '\u{81e}', '\u{81f}', '\u{820}', '\u{821}', '\u{822}',
    '\u{823}', '\u{825}', '\u{826}', '\u{827}', '\u{829}', '\u{82a}', '\u{82b}', '\u{82c}',
];
