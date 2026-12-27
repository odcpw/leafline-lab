//! Prose positions are byte offsets in the *displayed* text, not the XML.
//! Keep figure alt text in that stream so search and saved marks agree.

use crate::model::{Block, Book, Chapter, Figure, Position};
use crate::paths::resolve;
use crate::xml::{Event, attr, local, scan};

fn clean(s: &str) -> String {
    let mut text = String::new();
    let mut space = false;
    for word in s.split_whitespace() {
        if space {
            text.push(' ');
        }
        for c in word.chars() {
            if !c.is_control() {
                text.push(c);
            }
        }
        space = true;
    }
    text
}

// Skip the matching close as well, including the close emitted for <tag/>.
// No recursion or stack of attribute lists, even for deeply nested hidden text.
fn after(events: &[Event], open: usize) -> usize {
    let mut depth = 1usize;
    let mut i = open + 1;
    while depth > 0 && i < events.len() {
        match &events[i] {
            Event::Open(_, _) => depth += 1,
            Event::Close(_) => depth -= 1,
            Event::Text(_) => {}
        }
        i += 1;
    }
    i
}

fn hidden(tag: &str, attrs: &[(String, String)]) -> bool {
    if matches!(tag, "script" | "style" | "math" | "noscript" | "template") {
        return true;
    }
    // `hidden=""` counts, so testing attr(...).is_empty() isn't enough.
    for pair in attrs {
        if pair.0.as_str() == "hidden" {
            return true;
        }
    }
    false
}

// Prefer the document title. If there is no explicit body, treat the input
// as a fragment, but still suppress the head and other non-prose subtrees.
fn document(events: &[Event]) -> (String, usize) {
    let mut title = String::new();
    let mut collecting = false;
    let mut i = 0;
    while i < events.len() {
        match &events[i] {
            Event::Open(name, attrs) => {
                let tag = local(name.as_str());
                if tag == "body" {
                    return (clean(title.as_str()), i);
                }
                if tag == "svg" || hidden(tag, attrs.as_slice()) {
                    i = after(events, i);
                    continue;
                }
                if tag == "title" && title.is_empty() {
                    collecting = true;
                }
            }
            Event::Close(name) => {
                if local(name.as_str()) == "title" {
                    collecting = false;
                }
            }
            Event::Text(text) => {
                if collecting {
                    title.push_str(text.as_str());
                }
            }
        }
        i += 1;
    }
    (clean(title.as_str()), 0)
}

// Only local archive members get paths. A drawing or embedded data image
// still has a position, but the common model has no embedded byte payload.
fn picture(base: &str, src: &str) -> Option<String> {
    let href = src.trim();
    if href.starts_with("data:image/") && href.contains(',') {
        return Some(String::new());
    }
    let (path, _) = href.split_once('?').unwrap_or((href, ""));
    if path.is_empty() || path.starts_with('#') {
        return None;
    }
    let member = resolve(base, path)?;
    if member.is_empty() || member.as_str() == base {
        return None;
    }
    Some(member)
}

// A viewport (including nested SVGs) is one picture. Many EPUBs use it
// solely as a wrapper for a single archive image, often via xlink:href.
fn svg(base: &str, contents: &[Event]) -> Option<String> {
    for event in contents {
        if let Event::Open(name, attrs) = event {
            if local(name.as_str()) == "image" {
                for pair in attrs {
                    if local(pair.0.as_str()) == "href" {
                        return picture(base, pair.1.as_str());
                    }
                }
                break;
            }
        }
    }
    Some(String::new())
}

#[derive(Default)]
struct Prose {
    chapter: Chapter,
    anchors: Vec<(String, Position)>,
    block: Block,
    space: bool,
    bold: usize,
    italic: usize,
    group: usize,
}

fn depth(n: usize, open: bool) -> usize {
    if open { n + 1 } else { n.saturating_sub(1) }
}

impl Prose {
    fn flush(&mut self) {
        if !self.block.text.is_empty() {
            if self.chapter.title.is_empty() && self.block.heading {
                self.chapter.title = self.block.text.clone();
            }
            let finished = std::mem::take(&mut self.block);
            self.chapter.blocks.push(finished);
        }
        self.space = false;
    }

    fn edge(&mut self, tag: &str, open: bool) {
        match tag {
            "hgroup" => self.group = depth(self.group, open),
            "b" | "strong" => self.bold = depth(self.bold, open),
            "em" | "i" | "cite" => self.italic = depth(self.italic, open),
            _ => {}
        }
        let heading = matches!(tag, "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "hgroup");
        let boundary = heading
            || matches!(
                tag,
                "p" | "div"
                    | "section"
                    | "article"
                    | "aside"
                    | "li"
                    | "blockquote"
                    | "br"
                    | "pre"
                    | "tr"
                    | "dt"
                    | "dd"
                    | "figure"
                    | "figcaption"
                    | "hr"
            );
        if boundary && (self.group == 0 || tag == "hgroup") {
            self.flush();
            self.block.heading = open && heading;
        } else if boundary || tag == "td" || tag == "th" {
            self.space = true;
        }
    }

    fn figure(&mut self, path: Option<String>, alt: &str) {
        let has_alt = !alt.trim().is_empty();
        let alt = clean(alt);
        let mut byte = self.block.text.len();
        if has_alt {
            if self.space && byte > 0 {
                self.block.text.push(' ');
                byte += 1;
            }
            self.block.text.push_str(alt.as_str());
            self.space = true;
        }
        if let Some(path) = path {
            let block = self.chapter.blocks.len();
            self.chapter.images.push(Figure {
                block,
                byte,
                alt,
                path,
            });
        }
    }

    fn open(&mut self, tag: &str, attrs: &[(String, String)], base: &str) {
        self.edge(tag, true);
        let mut id = attr(attrs, "id");
        if id.is_empty() {
            id = attr(attrs, "name");
        }
        if !id.is_empty() {
            let pos = Position {
                chapter: 0,
                block: self.chapter.blocks.len(),
                byte: self.block.text.len(),
            };
            self.anchors.push((String::from(id), pos));
        }
        if tag == "li" {
            self.block.text.push('•');
            self.space = true;
        } else if tag == "img" {
            self.figure(picture(base, attr(attrs, "src")), attr(attrs, "alt"));
        } else if tag == "object" && attr(attrs, "type").starts_with("image/") {
            self.figure(picture(base, attr(attrs, "data")), "");
        }
    }

    fn text(&mut self, text: &str) {
        let start = self.block.text.len();
        for c in text.chars() {
            if c.is_whitespace() {
                self.space = true;
            } else if !c.is_control() {
                if self.space && !self.block.text.is_empty() {
                    self.block.text.push(' ');
                }
                self.space = false;
                self.block.text.push(c);
            }
        }
        let end = self.block.text.len();
        if start < end && (self.bold > 0 || self.italic > 0) {
            self.block.emphasis.push((start, end, self.bold > 0));
        }
    }

    fn finish(mut self) -> (Chapter, Vec<(String, Position)>) {
        self.flush();
        if self.chapter.blocks.is_empty() {
            if self.chapter.images.is_empty() {
                // No readable content: let the spine loader omit this member.
                return (self.chapter, Vec::new());
            }
            self.chapter.blocks.push(Block::default());
        }
        // Anchors and plates between paragraphs point at the next paragraph.
        // After the last paragraph there isn't one: use its end instead.
        let last = self.chapter.blocks.len() - 1;
        let end = self.chapter.blocks[last].text.len();
        for anchor in &mut self.anchors {
            if anchor.1.block > last {
                anchor.1 = Position {
                    chapter: 0,
                    block: last,
                    byte: end,
                };
            }
        }
        for image in &mut self.chapter.images {
            if image.block > last {
                image.block = last;
                image.byte = end;
            }
        }
        (self.chapter, self.anchors)
    }
}

pub fn chapter(input: &str, base: &str) -> Result<(Chapter, Vec<(String, Position)>), String> {
    let events = scan(input)?;
    let (title, mut i) = document(events.as_slice());
    let mut prose = Prose::default();
    prose.chapter.title = title;
    while i < events.len() {
        match &events[i] {
            Event::Open(name, attrs) => {
                let tag = local(name.as_str());
                if tag == "head" || tag == "title" || hidden(tag, attrs.as_slice()) {
                    if tag == "body" {
                        break;
                    }
                    i = after(events.as_slice(), i);
                    continue;
                }
                if tag == "svg" {
                    let next = after(events.as_slice(), i);
                    prose.figure(svg(base, &events[i + 1..next]), "");
                    i = next;
                    continue;
                }
                prose.open(tag, attrs.as_slice(), base);
            }
            Event::Close(name) => {
                let tag = local(name.as_str());
                if tag == "body" {
                    break;
                }
                prose.edge(tag, false);
            }
            Event::Text(text) => prose.text(text.as_str()),
        }
        i += 1;
    }
    Ok(prose.finish())
}

// Treat CRLF as one break and lone CR as a break, without copying a whole
// book just to canonicalize line endings. Both delimiters are one byte.
fn line(input: &str) -> (&str, &str) {
    for (i, c) in input.char_indices() {
        if c == '\n' || c == '\r' {
            let mut tail = &input[i + 1..];
            if c == '\r' && tail.starts_with('\n') {
                tail = &tail[1..];
            }
            return (&input[..i], tail);
        }
    }
    (input, "")
}

fn paragraph(ch: &mut Chapter, raw: &mut String) {
    if !raw.is_empty() {
        let text = clean(raw.as_str());
        if !text.trim().is_empty() {
            ch.blocks.push(Block {
                text,
                heading: false,
                emphasis: Vec::new(),
            });
        }
        raw.clear();
    }
}

pub fn plain(input: &str, name: &str) -> Result<Book, String> {
    if input.len() > 8 * 1024 * 1024 {
        return Err(String::from("Text file exceeds 8 MiB"));
    }
    let mut chapter = Chapter::default();
    chapter.title = String::from("Text");
    let mut raw = String::new();
    let mut rest = input.trim_start_matches('\u{feff}');
    let mut front = Chapter::default();
    let mut budget = 16384usize;
    while !rest.is_empty() {
        let (s, next) = line(rest);
        rest = next;
        let trimmed = s.trim();
        // Metadata sees physical lines, not reflowed paragraphs: e.g. Title:
        // and Author: may be consecutive lines with no intervening blank.
        if front.blocks.len() < 64 && budget > 0 {
            let field = if trimmed.is_empty() { "" } else { s };
            if field.len() <= budget {
                budget -= field.len();
                let mut block = Block::default();
                block.text = String::from(field);
                front.blocks.push(block);
            } else {
                budget = 0;
            }
        }
        if trimmed.is_empty() {
            paragraph(&mut chapter, &mut raw);
        } else {
            if !raw.is_empty() {
                raw.push(' ');
            }
            raw.push_str(trimmed);
        }
    }
    paragraph(&mut chapter, &mut raw);
    if chapter.blocks.is_empty() {
        return Err(String::from("This text file is empty"));
    }
    if front.blocks.is_empty() {
        // Even the first physical line exceeded the metadata budget.
        front.blocks.push(Block::default());
    }
    let mut book = Book::default();
    book.chapters.push(front);
    crate::epub::fill_missing(&mut book, name);
    book.chapters.clear();
    book.toc.push((chapter.title.clone(), Position::default()));
    book.chapters.push(chapter);
    Ok(book)
}
