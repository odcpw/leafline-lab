//! Literal, case-insensitive find in reading order, as in febookreader's Find panel.

use crate::kernels;
use crate::model::{Book, Mark, Position};

// A representative for Unicode simple case equivalence, not full lowercasing.
// One scalar in, one scalar out: e.g. Σ, σ and ς agree, but ß never consumes ss.
fn fold_char(c: char) -> char {
    if c.is_ascii() {
        return c.to_ascii_lowercase();
    }
    match c {
        // Neither dotted nor dotless I participates in the default I/i pair.
        '\u{130}' | '\u{131}' => c,
        // Simple pairs whose shared uppercase spelling is multiple characters.
        '\u{1fd3}' => '\u{390}',
        '\u{1fe3}' => '\u{3b0}',
        '\u{fb05}' => '\u{fb06}',
        _ => {
            let mut upper = c.to_uppercase();
            let first = upper.next().unwrap_or(c);
            let single = if upper.next().is_none() { first } else { c };
            single.to_lowercase().next().unwrap_or(c)
        }
    }
}

// Reuse one block buffer. Report whether byte positions need translation.
fn fold(text: &str, ascii_only: bool, out: &mut String) -> bool {
    out.clear();
    if ascii_only || text.is_ascii() {
        out.push_str(text);
        out.make_ascii_lowercase();
        return false;
    }
    out.reserve(text.len());
    let mut shifted = false;
    for c in text.chars() {
        let mapped = fold_char(c);
        if mapped.len_utf8() != c.len_utf8() {
            shifted = true;
        }
        out.push(mapped);
    }
    shifted
}

// KMP prefix lengths keep near-misses linear even in a long repeated passage.
fn advance(needle: &[u8], links: &[usize], mut matched: usize, byte: u8) -> usize {
    while matched > 0 && needle[matched] != byte {
        matched = links[matched - 1];
    }
    if needle[matched] == byte {
        matched + 1
    } else {
        0
    }
}

fn prefixes(needle: &[u8]) -> Vec<usize> {
    let mut links = Vec::with_capacity(needle.len());
    links.push(0usize);
    let mut matched = 0usize;
    for i in 1..needle.len() {
        matched = advance(needle, links.as_slice(), matched, needle[i]);
        links.push(matched);
    }
    links
}

fn next_match(text: &[u8], needle: &[u8], links: &[usize]) -> Option<usize> {
    let mut i = 0usize;
    let mut matched = 0usize;
    while i < text.len() {
        if matched == 0 {
            i += kernels::find(&text[i..], needle[0]);
            if i == text.len() {
                return None;
            }
            matched = 1;
        } else {
            matched = advance(needle, links, matched, text[i]);
        }
        i += 1;
        if matched == needle.len() {
            return Some(i - matched);
        }
    }
    None
}

fn excerpt(text: &str, at: usize) -> String {
    // panel::excerpt includes the 19th preceding scalar and 94 from the hit.
    let lo = match text[..at].char_indices().nth_back(18) {
        Some((i, _)) => i,
        None => 0,
    };
    let hi = match text[at..].char_indices().nth(94) {
        Some((i, _)) => at + i,
        None => text.len(),
    };
    let mut result = String::with_capacity(hi - lo + 6);
    if lo > 0 {
        result.push('…');
    }
    result.push_str(&text[lo..hi]);
    if hi < text.len() {
        result.push('…');
    }
    result
}

/// Non-overlapping matches within blocks. `limit` is shared across chapters.
/// A hit consumes `query.trim().chars().count()` scalars of the original block.
pub fn search(book: &Book, query: &str, limit: usize) -> Vec<Mark> {
    let mut hits = Vec::new();
    let q = query.trim();
    if limit == 0 || q.is_empty() {
        return hits;
    }
    let mut pattern = String::new();
    fold(q, false, &mut pattern);
    let needle = pattern.as_bytes();
    let links = prefixes(needle);
    // Only long s and the Kelvin sign can fold from non-ASCII into ASCII.
    let ascii_only = needle.is_ascii() && !needle.contains(&b's') && !needle.contains(&b'k');
    let mut buffer = String::new();
    for (chapter, ch) in book.chapters.iter().enumerate() {
        for (block, b) in ch.blocks.iter().enumerate() {
            let text = b.text.as_str();
            let shifted = fold(text, ascii_only, &mut buffer);
            let folded = buffer.as_str();
            let bytes = folded.as_bytes();
            let mut start = 0usize;
            let mut previous = 0usize;
            let mut byte = 0usize;
            while let Some(offset) = next_match(&bytes[start..], needle, links.as_slice()) {
                let at = start + offset;
                if shifted {
                    // Equal scalar counts, possibly unequal byte widths. Walk only
                    // the gap from the previous hit, never the whole prefix again.
                    let gap = folded[previous..at].chars().count();
                    let step = text[byte..].char_indices().nth(gap).unwrap().0;
                    byte += step;
                    previous = at;
                } else {
                    byte = at;
                }
                hits.push(Mark {
                    pos: Position {
                        chapter,
                        block,
                        byte,
                    },
                    text: excerpt(text, byte),
                    note: String::new(),
                });
                if hits.len() == limit {
                    return hits;
                }
                start = at + needle.len();
            }
        }
    }
    hits
}
