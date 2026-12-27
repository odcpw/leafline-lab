//! Resolve links only after empty pages and duplicate jacket images are removed.
use super::package::Package;
use super::{MAX_LINKS, PATH_LIMIT, Source, end_of, has, words};
use crate::model::{Book, Chapter, Position};
use crate::paths::{fragment, resolve};
use crate::xml::{Event, attr, local};
use std::collections::BTreeMap;

struct Page {
    number: usize,
    anchors: BTreeMap<String, Position>,
}

#[derive(Default)]
pub(super) struct Index {
    pages: BTreeMap<String, Page>,
}

impl Index {
    pub fn add(
        &mut self,
        path: &str,
        number: usize,
        ch: &Chapter,
        anchors: Vec<(String, Position)>,
    ) {
        let mut page = Page {
            number,
            anchors: BTreeMap::new(),
        };
        for (key, mut pos) in anchors {
            pos.chapter = number;
            if pos.block >= ch.blocks.len() {
                pos.block = ch.blocks.len() - 1;
                pos.byte = ch.blocks[pos.block].text.len();
            } else {
                pos.byte = ch.blocks[pos.block].text.floor_char_boundary(pos.byte);
            }
            page.anchors.insert(key, pos);
        }
        self.pages.insert(path.to_string(), page);
    }

    fn locate(&self, base: &str, href: &str) -> Option<Position> {
        if href.is_empty() || href.len() > PATH_LIMIT {
            return None;
        }
        let path = resolve(base, href)?;
        let page = self.pages.get(&path)?;
        let key = fragment(href);
        if !key.is_empty() {
            if let Some(pos) = page.anchors.get(&key) {
                return Some(*pos);
            }
        }
        // A publisher's stale fragment should still lead to the right chapter.
        Some(Position {
            chapter: page.number,
            block: 0,
            byte: 0,
        })
    }
}

fn kind(attrs: &[(String, String)], value: &str) -> bool {
    for (name, tokens) in attrs {
        if local(name) == "type" && has(tokens, value) {
            return true;
        }
    }
    false
}

fn html(events: &[Event], base: &str, index: &Index, book: &mut Book) -> Result<(), String> {
    let mut sections = Vec::new();
    let mut i = 0usize;
    while i < events.len() {
        match &events[i] {
            Event::Open(tag, attrs) => {
                if local(tag) == "nav" {
                    let toc = kind(attrs, "toc") || has(attr(attrs, "role"), "doc-toc");
                    sections.push((toc, kind(attrs, "landmarks")));
                } else if local(tag) == "a" && !sections.is_empty() {
                    let (toc, landmarks) = sections[sections.len() - 1];
                    let end = end_of(events, i);
                    if let Some(pos) = index.locate(base, attr(attrs, "href")) {
                        if toc {
                            let label = words(&events[i + 1..end]);
                            if !label.is_empty() {
                                if book.toc.len() >= MAX_LINKS {
                                    return Err("Too many EPUB navigation links".to_string());
                                }
                                book.toc.push((label, pos));
                            }
                        }
                        if landmarks && kind(attrs, "bodymatter") {
                            book.start = pos;
                        }
                    }
                    i = end;
                }
            }
            Event::Close(tag) => {
                if local(tag) == "nav" {
                    sections.pop();
                }
            }
            Event::Text(_) => {}
        }
        i += 1;
    }
    Ok(())
}

#[derive(Default)]
struct Point {
    label: String,
    pos: Option<Position>,
}

fn ncx(events: &[Event], base: &str, index: &Index, book: &mut Book) -> Result<(), String> {
    // Allocate each point on entry (pre-order), not on exit: a parent's title
    // must win over a nested section's even if both target the same chapter.
    let mut points = Vec::new();
    let mut stack = Vec::new();
    let mut depth = 0usize;
    let mut i = 0usize;
    while i < events.len() {
        match &events[i] {
            Event::Open(tag, attrs) => {
                let name = local(tag);
                if name == "navpoint" {
                    if points.len() >= MAX_LINKS {
                        return Err("Too many EPUB NCX points".to_string());
                    }
                    stack.push((depth + 1, points.len()));
                    points.push(Point::default());
                } else if let Some(&(parent, n)) = stack.last() {
                    if depth == parent && name == "navlabel" {
                        let end = end_of(events, i);
                        if points[n].label.is_empty() {
                            points[n].label = words(&events[i + 1..end]);
                        }
                        i = end + 1;
                        continue;
                    }
                    if depth == parent && name == "content" {
                        points[n].pos = index.locate(base, attr(attrs, "src"));
                    }
                }
                depth += 1;
            }
            Event::Close(tag) => {
                if local(tag) == "navpoint" {
                    stack.pop();
                }
                depth -= 1;
            }
            Event::Text(_) => {}
        }
        i += 1;
    }
    for point in points {
        if let Some(pos) = point.pos {
            if !point.label.is_empty() {
                book.toc.push((point.label, pos));
            }
        }
    }
    Ok(())
}

pub(super) fn read(
    src: &mut Source<'_>,
    pkg: &Package,
    index: &Index,
    book: &mut Book,
) -> Result<(), String> {
    html(&src.optional(&pkg.nav)?, &pkg.nav, index, book)?;
    if book.toc.is_empty() {
        ncx(&src.optional(&pkg.ncx)?, &pkg.ncx, index, book)?;
    }
    // A landmark alone does not count as a TOC. Preserve every usable label,
    // then give each otherwise unlisted chapter exactly one destination.
    let mut covered = vec![false; book.chapters.len()];
    for (title, pos) in &book.toc {
        if !covered[pos.chapter] {
            book.chapters[pos.chapter].title = title.clone();
            covered[pos.chapter] = true;
        }
    }
    for n in 0..book.chapters.len() {
        if !covered[n] {
            let title = book.chapters[n].title.clone();
            book.toc.push((
                title,
                Position {
                    chapter: n,
                    block: 0,
                    byte: 0,
                },
            ));
        }
    }
    book.toc
        .sort_by_key(|entry: &(String, Position)| (entry.1.chapter, entry.1.block, entry.1.byte));
    Ok(())
}
