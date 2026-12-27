//! Local Kitty graphics transfer: PNG payload only; never send a filename.
use crate::catalog::OpenBook;
use crate::model::Screen;
use crate::{art, catalog};
use std::env;

fn encode(bytes: &[u8]) -> String {
    let abc = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::new();
    for triple in bytes.chunks(3) {
        let a = triple[0] as usize;
        let b = if triple.len() > 1 {
            triple[1] as usize
        } else {
            0
        };
        let c = if triple.len() > 2 {
            triple[2] as usize
        } else {
            0
        };
        out.push(abc[a >> 2] as char);
        out.push(abc[((a & 3) << 4) | (b >> 4)] as char);
        out.push(if triple.len() > 1 {
            abc[((b & 15) << 2) | (c >> 6)] as char
        } else {
            '='
        });
        out.push(if triple.len() > 2 {
            abc[c & 63] as char
        } else {
            '='
        });
    }
    out
}

pub fn display(
    opened: &OpenBook,
    screen: &Screen,
    illustration: Option<usize>,
) -> Result<String, String> {
    let b = &opened.book;
    let mut member = b.cover.as_str();
    if let Some(index) = illustration {
        let ch = &b.chapters[screen.pos.chapter];
        let image = ch.images.get(index);
        let Some(im) = image else {
            return Err("No illustration here".to_string());
        };
        member = &im.path;
    }
    let term = env::var("TERM").unwrap_or_default();
    if term != "xterm-kitty" && term != "xterm-ghostty" {
        return Err("Preview requires Kitty or Ghostty".to_string());
    }
    let data = catalog::cover_bytes(opened, member)?;
    let bytes = art::thumbnail(
        &data,
        screen.width.min(140) * 8,
        screen.height.min(100).saturating_sub(2) * 16,
    )?;
    let mut text = String::from("\x1b[2J\x1b[HArtwork · Esc to return\r\n");
    let mut offset = 0;
    while offset < bytes.len() {
        let end = (offset + 3072).min(bytes.len());
        if offset == 0 {
            text.push_str("\x1b_Ga=T,f=100,t=d,i=3819,q=2,");
        } else {
            text.push_str("\x1b_Gq=2,");
        }
        if end < bytes.len() {
            text.push_str("m=1;");
        } else {
            text.push_str("m=0;");
        }
        text.push_str(&encode(&bytes[offset..end]));
        text.push_str("\x1b\\");
        offset = end;
    }
    Ok(text)
}
pub const CLEAR: &str = "\x1b_Ga=d,d=I,i=3819,q=2\x1b\\";
