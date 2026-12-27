//! Extended graphemes (UAX #29) and their terminal cell widths. No allocation
//! or look-behind, even for unbounded runs of accents or joined pictographs.

use super::unicode_data::RUNS;

// Bottom nibble: Grapheme_Cluster_Break, refined for GB9c and GB11.
const CONTROL: u32 = 1;
const EXTEND: u32 = 2;
const ZWJ: u32 = 3;
const REGIONAL: u32 = 4;
const PREPEND: u32 = 5;
const SPACING: u32 = 6;
const L: u32 = 7;
const V: u32 = 8;
const T: u32 = 9;
const LV: u32 = 10;
const LVT: u32 = 11;
const PICTOGRAPH: u32 = 12;
const CONSONANT: u32 = 13;
const LINKER: u32 = 14;
const ZWNJ: u32 = 15;

// Bits 4..5: ordinary width. Bits 6..8: emoji properties.
const EMOJI: u32 = 64;
const PRESENTATION: u32 = 128;
const MODIFIER_BASE: u32 = 256;

fn properties(c: char) -> u32 {
    let code = c as u32;
    // C0/DEL/C1 are shown as spaces by clip().
    if code < 0xa0 {
        if c == '#' || c == '*' || ('0' <= c && c <= '9') {
            return 16 | EMOJI;
        }
        return 16;
    }
    if 0x4e00 <= code && code <= 0x9fff {
        return 32;
    }
    // The syllable types alternate in 28-code-point groups.
    if 0xac00 <= code && code <= 0xd7a3 {
        return 32 | if (code - 0xac00) % 28 == 0 { LV } else { LVT };
    }
    if code == 0x17d8 {
        return 48; // Khmer sign beyyal
    }
    // Entries store the last code point of a run above its nine property bits.
    let runs = RUNS;
    let mut low = 0;
    let mut high = runs.len();
    while low < high {
        let mid = low + (high - low) / 2;
        if runs[mid] >> 9 < code {
            low = mid + 1;
        } else {
            high = mid;
        }
    }
    runs[low] & 511
}

fn hangul(left: u32, right: u32) -> bool {
    (left == L && (right == L || right == V || right == LV || right == LVT))
        || ((left == LV || left == V) && (right == V || right == T))
        || ((left == LVT || left == T) && right == T)
}

fn extender(kind: u32) -> bool {
    kind == EXTEND || kind == LINKER || kind == ZWNJ
}

/// Return (next byte boundary, cells). `start` is at a nonempty UTF-8 suffix.
pub(super) fn next(s: &str, start: usize) -> (usize, usize) {
    let bytes = s.as_bytes();
    // Nothing below U+0300 can extend an ASCII base. Otherwise even a space
    // might have a combining mark and must not be broken off on its own.
    if bytes[start] < 128 && (start + 1 == bytes.len() || bytes[start + 1] < 0xcc) {
        return (start + 1, 1);
    }
    let suffix = &s[start..];
    let mut chars = suffix.chars();
    let first = chars.next().unwrap();
    let mut end = start + first.len_utf8();
    let mut prev = properties(first);
    let mut left = prev & 15;
    let mut width = ((prev >> 4) & 3) as usize;
    let mut modifier_base = prev & MODIFIER_BASE != 0;
    let mut pictograph = left == PICTOGRAPH;
    let mut joined = false;
    let mut paired = false;
    let mut consonant = left == CONSONANT;
    let mut linked = false;
    for c in chars {
        if c.is_ascii() && left != PREPEND {
            break;
        }
        let info = properties(c);
        let kind = info & 15;
        if left == CONTROL || kind == CONTROL {
            break;
        }
        let flag = left == REGIONAL && kind == REGIONAL && !paired;
        let zwj_emoji = joined && kind == PICTOGRAPH;
        if !(extender(kind)
            || kind == ZWJ
            || kind == SPACING
            || left == PREPEND
            || hangul(left, kind)
            || (linked && kind == CONSONANT)
            || zwj_emoji
            || flag)
        {
            break;
        }

        // Modify the base's presentation, rather than counting extra cells
        // for selectors, skin tones or successive parts of a ZWJ sequence.
        if zwj_emoji
            || (modifier_base && '\u{1f3fb}' <= c && c <= '\u{1f3ff}')
            || (c == '\u{fe0f}' && prev & EMOJI != 0)
        {
            width = 2;
        } else if c == '\u{fe0e}' && prev & PRESENTATION != 0 {
            width = 1;
        } else {
            width += ((info >> 4) & 3) as usize;
        }
        if c != '\u{fe0f}' {
            modifier_base = info & MODIFIER_BASE != 0;
        }
        // GB9c: a consonant followed by InCB Extend/Linker, with at least
        // one Linker. ZWJ extends this chain, but ZWNJ breaks it.
        if kind == LINKER {
            linked = consonant;
        } else if kind != EXTEND && kind != ZWJ {
            consonant = kind == CONSONANT;
            linked = false;
        }
        // GB11: Extended_Pictographic Extend* ZWJ × Extended_Pictographic.
        joined = pictograph && kind == ZWJ;
        if !extender(kind) {
            pictograph = kind == PICTOGRAPH;
        }
        paired = flag;
        prev = info;
        left = kind;
        end += c.len_utf8();
    }
    (end, width)
}
