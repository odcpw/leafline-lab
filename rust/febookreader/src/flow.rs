use crate::book::{Book, Chapter, Illustration, Position};
use std::ops::Range;
#[cfg(not(feature = "frankensuite"))]
use unicode_segmentation::UnicodeSegmentation;
#[cfg(any(test, not(feature = "frankensuite")))]
use unicode_width::UnicodeWidthStr;

#[derive(Debug)]
pub struct Row {
    pub block: usize,
    pub bytes: Range<usize>,
    pub image: Option<usize>,
    pub height: usize,
}
#[derive(Copy, Clone, Eq, PartialEq, Debug)]
pub struct Spacing {
    pub paragraph: usize,
    pub indent: usize,
    pub line: usize,
}
impl Default for Spacing {
    fn default() -> Self {
        Self {
            paragraph: 1,
            indent: 0,
            line: 0,
        }
    }
}
impl Row {
    fn text(block: usize, bytes: Range<usize>) -> Self {
        Self {
            block,
            bytes,
            image: None,
            height: 1,
        }
    }
    pub fn gap(&self) -> bool {
        self.image.is_none() && self.bytes.is_empty()
    }
}

/// One logical row per line or illustration. Page boundaries fall between
/// rows, so a picture is always visible in full, even after a resize.
pub struct Flow {
    pub spacing: Spacing,
    pub rows: Vec<Row>,
    pub width: usize,
    pub height: usize,
    pub chapter: usize,
    pub pages: Vec<usize>,
    image_rows: Vec<usize>,
}

impl Flow {
    pub fn new(book: &Book, chapter: usize, width: usize, height: usize, spacing: Spacing) -> Self {
        let native = crate::cover::Cover::inline_supported();
        let ch = &book.chapters[chapter];
        Self::layout(ch, chapter, width, height, spacing, |fig| {
            if !native {
                return 1;
            }
            let Some((w, h)) = book.dimensions(fig) else {
                return 1;
            };
            // Ghostty cells are approximately twice as tall as they are wide.
            // Small decorations should stay small even on a wide desktop.
            let cols = width.min((w as usize).div_ceil(10));
            let rows = (cols as f64 * h as f64 / (2.0 * w as f64)).ceil() as usize;
            let limit = if ch.image_only() {
                height
            } else {
                height * 2 / 3
            };
            rows.clamp(1, limit.max(1))
        })
    }
    fn layout(
        ch: &Chapter,
        chapter: usize,
        width: usize,
        height: usize,
        spacing: Spacing,
        measure: impl Fn(&Illustration) -> usize,
    ) -> Self {
        let mut rows = Vec::new();
        let mut image_rows = Vec::new();
        let mut images = ch.images.iter().enumerate().peekable();
        for (block, b) in ch.blocks.iter().enumerate() {
            let skip_title = block == 0
                && b.heading
                && ch.blocks.len() > 1
                && title_key(&b.text) == title_key(&ch.title);
            let mut from = 0;
            loop {
                let picture = images.next_if(|(_, img)| img.block == block);
                let end = picture.map_or(b.text.len(), |(_, img)| img.bytes.start);
                let segment = &b.text[from..end];
                let trimmed = segment.trim();
                if !skip_title && !trimmed.is_empty() {
                    paragraph_gap(&mut rows, spacing.paragraph);
                    let offset = from + segment.len() - segment.trim_start().len();
                    let inset = if b.heading || offset != 0 {
                        0
                    } else {
                        spacing.indent.min(width.saturating_sub(2))
                    };
                    wrap_first(trimmed, width, inset, |bytes| {
                        let start = offset + bytes.start;
                        if bytes.start > 0 {
                            for _ in 0..spacing.line {
                                rows.push(Row::text(block, start..start));
                            }
                        }
                        rows.push(Row::text(block, start..offset + bytes.end));
                    });
                }
                let Some((index, img)) = picture else { break };
                paragraph_gap(&mut rows, spacing.paragraph);
                image_rows.push(rows.len());
                rows.push(Row {
                    block,
                    bytes: img.bytes.clone(),
                    image: Some(index),
                    height: measure(img).clamp(1, height.max(1)),
                });
                from = img.bytes.end;
            }
        }
        let mut flow = Self {
            rows,
            spacing,
            chapter,
            width,
            height: height.max(1),
            pages: vec![],
            image_rows,
        };
        let mut start = 0;
        while start < flow.rows.len() {
            flow.pages.push(start);
            start = flow.next_page(start);
        }
        flow
    }

    pub fn line(&self, pos: Position) -> usize {
        if let Some(i) = pos.image.and_then(|i| self.image_rows.get(i)) {
            return *i;
        }
        self.rows
            .partition_point(|r| (r.block, r.bytes.start) <= (pos.block, pos.byte))
            .saturating_sub(1)
    }
    pub fn position(&self, line: usize) -> Position {
        let r = &self.rows[line];
        Position {
            chapter: self.chapter,
            block: r.block,
            byte: r.bytes.start,
            image: r.image,
        }
    }
    pub fn page(&self, line: usize) -> usize {
        self.pages
            .partition_point(|&start| start <= line)
            .saturating_sub(1)
    }
    pub fn visible(&self, start: usize) -> impl Iterator<Item = (usize, &Row)> {
        self.rows[start..].iter().scan(0, |y, row| {
            let top = *y;
            *y += row.height;
            (*y <= self.height).then_some((top, row))
        })
    }
    pub fn next_page(&self, start: usize) -> usize {
        let mut next = start + self.visible(start).count();
        while next < self.rows.len() && self.rows[next].gap() {
            next += 1;
        }
        next
    }
}

fn paragraph_gap(rows: &mut Vec<Row>, lines: usize) {
    if let Some(prev) = rows.last() {
        let block = prev.block;
        let end = prev.bytes.end;
        for _ in 0..lines {
            rows.push(Row::text(block, end..end));
        }
    }
}
fn title_key(s: &str) -> String {
    s.chars()
        .filter(|c| c.is_alphanumeric())
        .flat_map(char::to_lowercase)
        .collect()
}

/// Byte ranges always end at a grapheme boundary. Break at spaces where possible,
/// then split overlong words by display cells (e.g. URLs and unspaced CJK text).
pub fn wrap(s: &str, width: usize, emit: impl FnMut(Range<usize>)) {
    wrap_first(s, width, 0, emit)
}
fn wrap_first(s: &str, width: usize, inset: usize, mut emit: impl FnMut(Range<usize>)) {
    let width = width.max(2);
    let mut start = 0;
    while start < s.len() {
        let mut used = if start == 0 { inset } else { 0 };
        let mut last_space = None;
        let mut end = s.len();
        #[cfg(not(feature = "frankensuite"))]
        let pieces = s[start..].grapheme_indices(true);
        #[cfg(feature = "frankensuite")]
        let pieces = ftui::text::graphemes(&s[start..]).scan(0usize, |byte, g| {
            let at = *byte;
            *byte += g.len();
            Some((at, g))
        });
        for (i, g) in pieces {
            if g == " " && i > 0 {
                last_space = Some(start + i);
            }
            #[cfg(feature = "frankensuite")]
            let cells = ftui::text::grapheme_width(g);
            #[cfg(not(feature = "frankensuite"))]
            let cells = UnicodeWidthStr::width(g);
            if used + cells > width && i > 0 {
                end = last_space.unwrap_or(start + i);
                break;
            }
            used += cells;
        }
        emit(start..end);
        start = end;
        while s.as_bytes().get(start) == Some(&b' ') {
            start += 1;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::book::Block;
    #[test]
    fn narrow_reflow_keeps_graphemes_and_bookmark_in_view() {
        let text = "A longwordwithnospaces 世界世界 👩‍🚀 cafe\u{301} abc";
        let mut chapter = Chapter::default();
        chapter.blocks.push(Block {
            text: text.into(),
            ..Default::default()
        });
        let pos = Position {
            chapter: 0,
            block: 0,
            byte: text.find('👩').unwrap(),
            image: None,
        };
        for width in [4, 6, 10, 21] {
            let layout = Flow::layout(&chapter, 0, width, 20, Spacing::default(), |_| 1);
            let keep = &layout.rows[layout.line(pos)];
            assert!(text[keep.bytes.clone()].contains("👩‍🚀"));
            let rows: Vec<_> = layout.rows.iter().map(|r| &text[r.bytes.clone()]).collect();
            assert!(rows.iter().all(|r| UnicodeWidthStr::width(*r) <= width));
            assert_eq!(rows.concat().replace(' ', ""), text.replace(' ', ""));
        }
    }
}
