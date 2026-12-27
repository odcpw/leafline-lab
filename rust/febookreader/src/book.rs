mod metadata;
use crate::backend::{self, Archive as ZipArchive};
use anyhow::{Context, Result, bail, ensure};
use ego_tree::iter::Edge;
use roxmltree::{Document, Node};
use scraper::{Html, Selector};
use std::cell::{OnceCell, RefCell};
use std::collections::HashMap;
use std::fs::File;
use std::io::{Cursor, Read, Seek};
use std::ops::Range;
use std::path::Path;

pub fn needs_metadata(title: &str, author: &str) -> bool {
    metadata::weak_title(title) || metadata::unknown(author)
}

pub const SAMPLE: &str = "leafline:willows";
const SAMPLE_EPUB: &[u8] = include_bytes!("../../../assets/the-wind-in-the-willows.epub");
const ENTRY_LIMIT: usize = 8 * 1024 * 1024;
const BOOK_LIMIT: usize = 64 * 1024 * 1024;

#[derive(Clone, Copy, Default, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub struct Position {
    pub chapter: usize,
    pub block: usize,
    pub byte: usize,
    pub image: Option<usize>,
}

trait ArchiveReader: Read + Seek + Send {}
impl<T: Read + Seek + Send> ArchiveReader for T {}
type Archive = ZipArchive<Box<dyn ArchiveReader>>;

#[derive(Debug)]
enum Source {
    Resource(String),
    Embedded(Vec<u8>),
}

#[derive(Debug)]
pub struct Illustration {
    pub block: usize,
    pub bytes: Range<usize>,
    source: Source,
    dimensions: OnceCell<Option<(u32, u32)>>,
}

impl Illustration {
    pub fn description<'a>(&self, ch: &'a Chapter) -> &'a str {
        let alt = &ch.blocks[self.block].text[self.bytes.clone()];
        if alt.is_empty() { "Illustration" } else { alt }
    }
}

fn resource(archive: &mut Archive, path: &str, limit: usize) -> Option<Vec<u8>> {
    let file = archive.by_name(path).ok()?;
    if file.size() > ENTRY_LIMIT as u64 {
        return None;
    }
    let mut bytes = Vec::new();
    file.take(limit.min(ENTRY_LIMIT + 1) as u64)
        .read_to_end(&mut bytes)
        .ok()?;
    (bytes.len() <= ENTRY_LIMIT).then_some(bytes)
}

#[derive(Default, Debug)]
pub struct Block {
    pub text: String,
    pub heading: bool,
    pub emphasis: Vec<(Range<usize>, bool)>, // true for bold, false for italic
}

#[derive(Default, Debug)]
pub struct Chapter {
    pub title: String,
    pub blocks: Vec<Block>,
    pub bytes: usize,
    pub images: Vec<Illustration>,
    anchors: HashMap<String, (usize, usize)>,
}

pub struct Book {
    #[cfg(feature = "frankensuite")]
    pub(super) search_index: OnceCell<Option<crate::frankensearch::Index>>,
    pub title: String,
    pub author: String,
    pub description: String,
    pub chapters: Vec<Chapter>,
    pub toc: Vec<(String, Position)>,
    pub start: Position,
    pub cover: Option<crate::cover::Cover>,
    prefix: Vec<usize>,
    archive: Option<RefCell<Archive>>,
    image_digest: String,
    fingerprint: OnceCell<String>,
    chapter_ids: Vec<usize>,
    reading_order: Vec<usize>,
}

impl Chapter {
    pub fn image_only(&self) -> bool {
        self.blocks.len() == 1 && self.blocks[0].text.is_empty() && !self.images.is_empty()
    }
    fn at(&self, chapter: usize, block: usize, byte: usize) -> Position {
        let image = self
            .images
            .iter()
            .position(|fig| fig.block == block && fig.bytes.start == byte);
        Position {
            chapter,
            block,
            byte,
            image,
        }
    }

    pub fn image_position(&self, chapter: usize, index: usize) -> Position {
        let image = &self.images[index];
        Position {
            chapter,
            block: image.block,
            byte: image.bytes.start,
            image: Some(index),
        }
    }
}

impl Book {
    // Preserve the original text-only chapter numbers on disk. Newly visible
    // plates follow them in storage, while the UI always follows the EPUB spine.
    pub fn stored(&self, pos: Position) -> Position {
        let ch = &self.chapters[pos.chapter];
        Position {
            chapter: self.chapter_ids[pos.chapter],
            block: pos.image.map_or(pos.block, |i| ch.blocks.len() + i),
            byte: pos.byte,
            image: None,
        }
    }
    pub fn restored(&self, mut pos: Position) -> Position {
        pos.chapter = self.reading_order.get(pos.chapter).copied().unwrap_or(0);
        let ch = &self.chapters[pos.chapter];
        if let Some(index) = pos.block.checked_sub(ch.blocks.len())
            && index < ch.images.len()
        {
            return ch.image_position(pos.chapter, index);
        }
        self.clamp(pos)
    }
    pub fn illustration(&self, chapter: usize, index: usize) -> Option<crate::cover::Cover> {
        let fig = &self.chapters[chapter].images[index];
        match &fig.source {
            Source::Resource(path) => {
                let bytes = resource(
                    &mut self.archive.as_ref()?.borrow_mut(),
                    path,
                    ENTRY_LIMIT + 1,
                )?;
                crate::cover::Cover::decode(&bytes)
            }
            Source::Embedded(bytes) => crate::cover::Cover::decode(bytes),
        }
    }
    pub fn dimensions(&self, fig: &Illustration) -> Option<(u32, u32)> {
        *fig.dimensions.get_or_init(|| {
            let header;
            let data = match &fig.source {
                Source::Resource(path) => {
                    header = resource(&mut self.archive.as_ref()?.borrow_mut(), path, 64 * 1024)?;
                    &header
                }
                Source::Embedded(data) => data,
            };
            crate::cover::dimensions(data)
        })
    }

    /// Chapter contents stay stable when a file or its containing folder moves.
    /// Never use a filename or title alone to attach private annotations.
    pub fn fingerprint(&self) -> String {
        self.fingerprint
            .get_or_init(|| self.compute_fingerprint())
            .clone()
    }

    fn compute_fingerprint(&self) -> String {
        let mut digest = blake3::Hasher::new();
        // The previous reader skipped image-only spine entries. Keep its text
        // fingerprint so an upgrade reconnects existing marks and annotations.
        if self.chapters.iter().all(Chapter::image_only) {
            // Two comics can have identical filenames and no searchable text.
            return self.image_digest.clone();
        }
        for chapter in self.chapters.iter().filter(|ch| !ch.image_only()) {
            digest.update(&(chapter.blocks.len() as u64).to_le_bytes());
            for block in &chapter.blocks {
                digest.update(&(block.text.len() as u64).to_le_bytes());
                digest.update(block.text.as_bytes());
            }
        }
        digest.finalize().to_hex().to_string()
    }

    pub fn open(key: &str) -> Result<Self> {
        Self::read(key, true, false)
    }

    /// Search skips image decoding, keeping memory tied to a single book's text.
    pub fn searchable(key: &str) -> Result<Self> {
        Self::read(key, false, false)
    }

    pub fn interactive(key: &str) -> Result<Self> {
        Self::read(key, true, true)
    }

    fn read(key: &str, with_cover: bool, interactive: bool) -> Result<Self> {
        if key == SAMPLE {
            return Self::epub(Cursor::new(SAMPLE_EPUB), with_cover, interactive);
        }
        let path = Path::new(key);
        ensure!(
            path.is_file(),
            "Not a regular book file: {}",
            path.display()
        );
        let file = File::open(path).with_context(|| format!("Open {}", path.display()))?;
        match path
            .extension()
            .and_then(|e| e.to_str())
            .unwrap_or("")
            .to_ascii_lowercase()
            .as_str()
        {
            "epub" => {
                let mut book = Self::epub(file, with_cover, interactive)?;
                let lines = book
                    .chapters
                    .iter()
                    .flat_map(|ch| &ch.blocks)
                    .map(|b| b.text.as_str());
                (book.title, book.author) = metadata::resolve(path, book.title, book.author, lines);
                Ok(book)
            }
            "txt" => {
                let mut raw = String::new();
                file.take(ENTRY_LIMIT as u64 + 1)
                    .read_to_string(&mut raw)
                    .context("Read UTF-8 text")?;
                ensure!(raw.len() <= ENTRY_LIMIT, "Text file exceeds 8 MiB");
                let mut chapter = Chapter {
                    title: "Text".into(),
                    ..Default::default()
                };
                let raw = raw.trim_start_matches('\u{feff}');
                let normalized;
                let raw = if raw.contains('\r') {
                    normalized = raw.replace("\r\n", "\n").replace('\r', "\n");
                    &normalized
                } else {
                    raw
                };
                let mut para = Vec::new();
                for s in raw.lines().chain(std::iter::once("")) {
                    if s.trim().is_empty() {
                        if !para.is_empty() {
                            chapter.blocks.push(Block {
                                text: if para.len() == 1 {
                                    clean(para[0])
                                } else {
                                    clean(&para.join(" "))
                                },
                                ..Default::default()
                            });
                            para.clear();
                        }
                    } else {
                        para.push(s.trim());
                    }
                }
                chapter.blocks.retain(|b| !b.text.trim().is_empty());
                ensure!(!chapter.blocks.is_empty(), "This text file is empty");
                let (title, author) =
                    metadata::resolve(path, String::new(), String::new(), raw.lines());
                Ok(Self::finish(
                    title,
                    author,
                    vec![chapter],
                    Vec::new(),
                    Position::default(),
                ))
            }
            _ => bail!("Choose a DRM-free EPUB or a UTF-8 .txt file"),
        }
    }

    fn finish(
        title: String,
        author: String,
        mut chapters: Vec<Chapter>,
        mut toc: Vec<(String, Position)>,
        start: Position,
    ) -> Self {
        let mut prefix = vec![0];
        for (chapter, ch) in chapters.iter_mut().enumerate() {
            ch.bytes = ch.blocks.iter().map(|b| b.text.len() + 1).sum();
            prefix.push(prefix[chapter] + ch.bytes);
            if !toc.iter().any(|(_, p)| p.chapter == chapter) {
                toc.push((ch.title.clone(), ch.at(chapter, 0, 0)));
            }
        }
        toc.sort_by_key(|(_, p)| *p);
        let mut reading_order: Vec<_> = (0..chapters.len()).collect();
        reading_order.sort_by_key(|&i| chapters[i].image_only());
        let mut chapter_ids = vec![0; chapters.len()];
        for (id, &i) in reading_order.iter().enumerate() {
            chapter_ids[i] = id;
        }
        Self {
            title,
            author,
            description: String::new(),
            chapters,
            toc,
            start,
            prefix,
            cover: None,
            archive: None,
            image_digest: String::new(),
            fingerprint: OnceCell::new(),
            #[cfg(feature = "frankensuite")]
            search_index: OnceCell::new(),
            chapter_ids,
            reading_order,
        }
    }

    pub fn chapter_start(&self, chapter: usize) -> Position {
        self.chapters[chapter].at(chapter, 0, 0)
    }

    pub fn clamp(&self, pos: Position) -> Position {
        let chapter = pos.chapter.min(self.chapters.len() - 1);
        let ch = &self.chapters[chapter];
        if let Some(index) = pos.image.filter(|&i| i < ch.images.len()) {
            return ch.image_position(chapter, index);
        }
        let block = pos.block.min(ch.blocks.len() - 1);
        let s = &ch.blocks[block].text;
        let byte = s.floor_char_boundary(pos.byte.min(s.len()));
        Position {
            chapter,
            block,
            byte,
            image: None,
        }
    }

    pub fn progress(&self, pos: Position) -> u8 {
        let ch = &self.chapters[pos.chapter];
        let done = self.prefix[pos.chapter]
            + ch.blocks[..pos.block]
                .iter()
                .map(|b| b.text.len() + 1)
                .sum::<usize>()
            + pos.byte;
        ((done * 100) / self.prefix.last().copied().unwrap_or(1).max(1)).min(100) as u8
    }

    fn epub(
        reader: impl Read + Seek + Send + 'static,
        with_cover: bool,
        interactive: bool,
    ) -> Result<Self> {
        let mut archive = ZipArchive::new(Box::new(reader) as Box<dyn ArchiveReader>)
            .context("Invalid EPUB archive")?;
        let mut budget = BOOK_LIMIT;
        let mut read = |name: &str| -> Result<String> {
            let file = archive
                .by_name(name)
                .with_context(|| format!("Missing EPUB resource {name}"))?;
            let limit = budget.min(ENTRY_LIMIT);
            ensure!(
                file.size() <= limit as u64,
                "EPUB text exceeds the reading limit at {name}"
            );
            let mut out = String::new();
            file.take(limit as u64 + 1)
                .read_to_string(&mut out)
                .with_context(|| format!("Cannot read {name} as UTF-8 text"))?;
            ensure!(
                out.len() <= limit,
                "EPUB text exceeds the reading limit at {name}"
            );
            budget -= out.len();
            Ok(out)
        };
        let container = read("META-INF/container.xml")?;
        let container = xml(&container)?;
        let package = container
            .descendants()
            .find(|n| named(*n, "rootfile"))
            .and_then(|n| n.attribute("full-path"))
            .context("EPUB container has no package")?;
        let opf = read(package)?;
        let opf = xml(&opf).context("Invalid EPUB package")?;
        let metadata = opf.descendants().find(|n| named(*n, "metadata"));
        let fields = || metadata.into_iter().flat_map(|m| m.children());
        let title = fields()
            .filter(|n| named(*n, "title"))
            .map(xml_text)
            .find(|s| !metadata::weak_title(s))
            .unwrap_or_default();
        let author = fields()
            .filter(|n| named(*n, "creator"))
            .map(xml_text)
            .filter(|s| !metadata::unknown(s))
            .collect::<Vec<_>>()
            .join(", ");
        let mut manifest = HashMap::new();
        let mut nav = None;
        let mut cover_path = None;
        let cover_id = fields()
            .find(|n| n.attribute("name") == Some("cover"))
            .and_then(|n| n.attribute("content"));
        for n in opf.descendants().filter(|n| named(*n, "item")) {
            if let (Some(id), Some(href)) = (n.attribute("id"), n.attribute("href"))
                && let Some((path, _)) = resolve(package, href)
            {
                if has(n.attribute("properties"), "nav") {
                    nav = Some(path.clone());
                }
                if has(n.attribute("properties"), "cover-image") || cover_id == Some(id) {
                    cover_path = Some(path.clone());
                }
                manifest.insert(id, (path, n.attribute("media-type").unwrap_or("")));
            }
        }
        if cover_path.is_none() {
            cover_path = opf
                .descendants()
                .find(|n| named(*n, "reference") && has(n.attribute("type"), "cover"))
                .and_then(|n| resolve(package, n.attribute("href")?))
                .map(|(p, _)| p);
        }
        // EPUB 2 guides commonly point at an XHTML wrapper around the jacket.
        if let Some((wrapper, _)) = manifest.values().find(|(path, mime)| {
            Some(path) == cover_path.as_ref()
                && matches!(*mime, "application/xhtml+xml" | "text/html")
        }) && let Ok(raw) = read(wrapper)
            && let Ok(doc) = xml(&raw)
        {
            cover_path = doc.descendants().find_map(|n| {
                let src = if named(n, "img") {
                    n.attribute("src")
                } else if named(n, "image") {
                    n.attributes()
                        .find(|a| a.name() == "href")
                        .map(|a| a.value())
                } else {
                    None
                };
                resolve(wrapper, src?).map(|(p, _)| p)
            });
        }
        let spine = opf
            .descendants()
            .find(|n| named(*n, "spine"))
            .context("EPUB has no reading order")?;
        let mut labels = Vec::new();
        let mut start_ref = None;
        if let Some(nav) = nav {
            let raw = read(&nav)?;
            if let Ok(doc) = xml(&raw) {
                for section in doc.descendants().filter(|n| named(*n, "nav")) {
                    let kind = epub_type(section);
                    for a in section.descendants().filter(|n| named(*n, "a")) {
                        if let Some(target) =
                            a.attribute("href").and_then(|href| resolve(&nav, href))
                        {
                            if has(kind, "toc") {
                                labels.push((xml_text(a), target));
                            } else if has(kind, "landmarks") && has(epub_type(a), "bodymatter") {
                                start_ref = Some(target);
                            }
                        }
                    }
                }
            }
        } else if let Some((ncx, _)) = spine.attribute("toc").and_then(|id| manifest.get(id)) {
            let raw = read(ncx)?;
            if let Ok(doc) = xml(&raw) {
                for n in doc.descendants().filter(|n| named(*n, "navPoint")) {
                    let target = n
                        .children()
                        .find(|c| named(*c, "content"))
                        .and_then(|c| c.attribute("src"))
                        .and_then(|s| resolve(ncx, s));
                    let label = n.children().find(|c| named(*c, "navLabel")).map(xml_text);
                    if let (Some(t), Some(l)) = (target, label) {
                        labels.push((l, t));
                    }
                }
            }
        }
        let mut chapters = Vec::new();
        let mut paths = HashMap::new();
        for item in spine.children().filter(|n| named(*n, "itemref")) {
            let id = item.attribute("idref").context("Spine item has no idref")?;
            let (path, mime) = manifest
                .get(id)
                .with_context(|| format!("Unknown spine item {id}"))?;
            let label = labels
                .iter()
                .find(|(_, (p, _))| p == path)
                .map(|(l, _)| l.as_str());
            let mut ch = if matches!(
                *mime,
                "application/xhtml+xml" | "text/html" | "application/xml"
            ) {
                html_chapter(&read(path)?, label, path)
            } else if mime.starts_with("image/") {
                let mut ch = Chapter {
                    title: label.unwrap_or_default().into(),
                    ..Default::default()
                };
                ch.images.push(Illustration {
                    block: 0,
                    bytes: 0..0,
                    source: Source::Resource(path.clone()),
                    dimensions: OnceCell::new(),
                });
                ch
            } else {
                continue;
            };
            // The jacket already has its own sidebar and Contents action.
            if let Some(path) = &cover_path {
                ch.images
                    .retain(|fig| !matches!(&fig.source, Source::Resource(src) if src == path));
            }
            if ch.blocks.is_empty() {
                if ch.images.is_empty() {
                    continue;
                }
                ch.blocks.push(Block::default());
            }
            // A plate following the last paragraph is anchored at its end.
            for fig in &mut ch.images {
                if fig.block == ch.blocks.len() {
                    fig.block -= 1;
                    let end = ch.blocks[fig.block].text.len();
                    fig.bytes = end..end;
                }
            }
            if ch.title.is_empty() {
                ch.title = format!("Section {}", chapters.len() + 1);
            }
            paths.insert(path.clone(), chapters.len());
            chapters.push(ch);
        }
        ensure!(!chapters.is_empty(), "This EPUB has no readable pages");
        let locate = |(path, frag): &(String, String)| {
            let chapter = *paths.get(path)?;
            let ch: &Chapter = &chapters[chapter];
            let (block, byte) = if frag.is_empty() {
                (0, 0)
            } else {
                *ch.anchors.get(frag).unwrap_or(&(0, 0))
            };
            if block >= ch.blocks.len() {
                let last = ch.blocks.len() - 1;
                Some(ch.at(chapter, last, ch.blocks[last].text.len()))
            } else {
                Some(ch.at(chapter, block, byte))
            }
        };
        let toc = labels
            .into_iter()
            .filter_map(|(l, t)| Some((l, locate(&t)?)))
            .collect();
        let start = start_ref
            .as_ref()
            .and_then(locate)
            .unwrap_or_else(|| chapters[0].at(0, 0, 0));
        let mut book = Self::finish(title, author, chapters, toc, start);
        if book.chapters.iter().all(Chapter::image_only) {
            let mut digest = blake3::Hasher::new();
            for ch in &book.chapters {
                for image in &ch.images {
                    match &image.source {
                        Source::Embedded(data) => {
                            digest.update(data);
                        }
                        Source::Resource(path) => {
                            digest.update(path.as_bytes());
                            if let Ok(file) = archive.by_name(path) {
                                digest.update(&file.crc32().to_le_bytes());
                                digest.update(&file.size().to_le_bytes());
                            }
                        }
                    }
                }
            }
            book.image_digest = digest.finalize().to_hex().to_string();
        }
        if !with_cover {
            return Ok(book);
        }
        if let Some(description) = fields().find(|n| named(*n, "description")).map(xml_text) {
            let html = Html::parse_fragment(&description);
            let raw = html.root_element().text().collect::<Vec<_>>().join(" ");
            book.description = clean(&raw).chars().take(3000).collect();
        }
        book.cover = cover_path
            .and_then(|path| resource(&mut archive, &path, ENTRY_LIMIT + 1))
            .and_then(|bytes| {
                use crate::cover::Cover;
                if let Some(path) = crate::store::thumbnail(&book.fingerprint()) {
                    if path.is_file() {
                        return Cover::deferred(bytes);
                    }
                    if interactive && !Cover::inline_supported() {
                        let mut cover = Cover::deferred(bytes)?;
                        cover.prepare_thumbnail(path);
                        return Some(cover);
                    }
                }
                Cover::decode(&bytes)
            });
        book.archive = Some(RefCell::new(archive));
        Ok(book)
    }
}

fn clean(s: &str) -> String {
    // Keep the prior order: split first, then strip controls within each
    // token. A token consisting only of controls still separates two spaces.
    let mut out = String::with_capacity(s.len());
    for (i, word) in s.split_whitespace().enumerate() {
        if i != 0 {
            out.push(' ');
        }
        out.extend(word.chars().filter(|c| !c.is_control()));
    }
    out
}
fn xml(s: &str) -> Result<Document<'_>> {
    Ok(Document::parse_with_options(
        s,
        roxmltree::ParsingOptions {
            allow_dtd: true,
            nodes_limit: 200_000,
            ..Default::default()
        },
    )?)
}
fn named(n: Node<'_, '_>, name: &str) -> bool {
    n.is_element() && n.tag_name().name() == name
}
fn xml_text(n: Node<'_, '_>) -> String {
    clean(
        &n.descendants()
            .filter(Node::is_text)
            .filter_map(|t| t.text())
            .collect::<String>(),
    )
}
fn epub_type<'a>(n: Node<'a, 'a>) -> Option<&'a str> {
    n.attribute(("http://www.idpf.org/2007/ops", "type"))
}
fn has(value: Option<&str>, part: &str) -> bool {
    value.is_some_and(|v| v.split_whitespace().any(|p| p == part))
}
fn resolve(base: &str, href: &str) -> Option<(String, String)> {
    let (path, frag) = href.split_once('#').unwrap_or((href, ""));
    let path = backend::decode_uri(path)?;
    if path.contains(':') || path.starts_with('/') {
        return None;
    }
    let mut parts: Vec<_> = base.split('/').collect();
    if !path.is_empty() {
        parts.pop();
        for segment in path.split('/') {
            match segment {
                "" | "." => {}
                ".." => {
                    parts.pop()?;
                }
                p => parts.push(p),
            }
        }
    }
    Some((parts.join("/"), backend::decode_uri(frag)?.into_owned()))
}

enum Token<'a> {
    Element {
        tag: &'a str,
        open: bool,
        id: Option<&'a str>,
        alt: Option<&'a str>,
        picture: Option<Source>,
        hidden: bool,
    },
    Text(&'a str),
}

fn picture(base: &str, src: &str) -> Option<Source> {
    let src = src.trim();
    if let Some(uri) = src.strip_prefix("data:image/") {
        let (mime, data) = uri.split_once(',')?;
        let bytes = if mime.ends_with(";base64") {
            backend::decode_image(data)?
        } else {
            backend::decode_bytes(data)
        };
        return Some(Source::Embedded(bytes));
    }
    let (path, _) = resolve(base, src.split('?').next()?)?;
    (path != base).then_some(Source::Resource(path))
}

fn svg_picture(base: &str, node: Node<'_, '_>, raw: &str) -> Option<Source> {
    // Publishers often wrap a JPEG in an SVG viewport. Follow its reference
    // inside this archive, never via the SVG renderer's filesystem resolver.
    if let Some(link) = node
        .descendants()
        .find(|c| named(*c, "image"))
        .and_then(|c| c.attributes().find(|a| a.name() == "href"))
        .filter(|a| !a.value().trim_start().starts_with("data:"))
    {
        return picture(base, link.value());
    }

    // An inline drawing may inherit namespaces from its XHTML document.
    // Supply them on the fragment before decoding it as a standalone SVG.
    let tag = raw.split_once('>')?.0;
    let name_end = tag.find([' ', '\t', '\n', '\r', '/']).unwrap_or(tag.len());
    let mut svg = String::from(&raw[..name_end]);
    let mut attrs = tag.split(['=', ' ', '\t', '\n', '\r']);
    if !attrs.clone().any(|name| name == "xmlns") {
        svg.push_str(r#" xmlns="http://www.w3.org/2000/svg""#);
    }
    if raw.contains("xlink:") && !attrs.any(|name| name == "xmlns:xlink") {
        svg.push_str(r#" xmlns:xlink="http://www.w3.org/1999/xlink""#);
    }
    svg.push_str(&raw[name_end..]);
    Some(Source::Embedded(svg.into_bytes()))
}

fn html_chapter(raw: &str, label: Option<&str>, base: &str) -> Chapter {
    // XHTML uses XML empty-element semantics, even for script and span.
    if let Ok(doc) = xml(raw)
        && let Some(body) = doc.descendants().find(|n| named(*n, "body"))
    {
        let title = doc
            .descendants()
            .find(|n| named(*n, "title"))
            .map(xml_text)
            .unwrap_or_default();
        let edges = std::iter::successors(Some((body, true)), |&(n, open)| {
            if open && named(n, "svg") {
                // The SVG subtree is one picture, even for nested viewports.
                Some((n, false))
            } else if open {
                Some(n.first_child().map_or((n, false), |child| (child, true)))
            } else if n == body {
                None
            } else {
                n.next_sibling()
                    .map(|next| (next, true))
                    .or_else(|| n.parent().map(|parent| (parent, false)))
            }
        });
        let tokens = edges.filter_map(|(n, open)| {
            if n.is_element() {
                Some(Token::Element {
                    tag: n.tag_name().name(),
                    open,
                    id: n.attribute("id").or_else(|| n.attribute("name")),
                    alt: n.attribute("alt"),
                    picture: if !open {
                        None
                    } else if named(n, "img") {
                        n.attribute("src").and_then(|src| picture(base, src))
                    } else if named(n, "svg") {
                        svg_picture(base, n, &raw[n.range()])
                    } else if named(n, "object")
                        && n.attribute("type").is_some_and(|s| s.starts_with("image/"))
                    {
                        n.attribute("data").and_then(|src| picture(base, src))
                    } else {
                        None
                    },
                    hidden: n.has_attribute("hidden"),
                })
            } else if open && n.is_text() {
                n.text().map(Token::Text)
            } else {
                None
            }
        });
        return chapter_from_tokens(label.unwrap_or(&title), tokens);
    }
    // Some older publishers put ordinary HTML in their EPUB spine.
    let html = Html::parse_document(raw);
    let title = html
        .select(&Selector::parse("head title").unwrap())
        .next()
        .map(|n| clean(&n.text().collect::<String>()))
        .unwrap_or_default();
    let root = html
        .select(&Selector::parse("body").unwrap())
        .next()
        .unwrap_or_else(|| html.root_element());
    let tokens = root.traverse().filter_map(|edge| {
        let (n, open) = match edge {
            Edge::Open(n) => (n, true),
            Edge::Close(n) => (n, false),
        };
        if let Some(e) = n.value().as_element() {
            Some(Token::Element {
                tag: e.name(),
                open,
                id: e.attr("id").or_else(|| e.attr("name")),
                alt: e.attr("alt"),
                picture: if open && e.name() == "img" {
                    e.attr("src").and_then(|src| picture(base, src))
                } else {
                    None
                },
                hidden: e.attr("hidden").is_some(),
            })
        } else if open {
            n.value().as_text().map(|t| Token::Text(t))
        } else {
            None
        }
    });
    chapter_from_tokens(label.unwrap_or(&title), tokens)
}

fn chapter_from_tokens<'a>(title: &str, tokens: impl Iterator<Item = Token<'a>>) -> Chapter {
    let mut ch = Chapter {
        title: title.into(),
        ..Default::default()
    };
    let mut block = Block::default();
    let (mut space, mut skipped, mut bold, mut italic, mut group) =
        (false, 0usize, 0usize, 0usize, 0usize);
    for token in tokens {
        if let Token::Element {
            tag,
            open,
            id,
            alt,
            picture,
            hidden,
        } = token
        {
            let mut figure = None;
            if skipped == 0
                && !hidden
                && open
                && let Some(source) = picture
            {
                let start = block.text.len();
                ch.images.push(Illustration {
                    block: ch.blocks.len(),
                    bytes: start..start,
                    source,
                    dimensions: OnceCell::new(),
                });
                figure = ch.images.last_mut();
            }
            if matches!(
                tag,
                "script" | "style" | "svg" | "math" | "noscript" | "template"
            ) || hidden
            {
                if open {
                    skipped += 1;
                } else {
                    skipped -= 1;
                }
                continue;
            }
            if skipped > 0 {
                continue;
            }
            if tag == "hgroup" {
                if open {
                    group += 1;
                } else {
                    group -= 1;
                }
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
            if boundary && (group == 0 || tag == "hgroup") {
                if !block.text.is_empty() {
                    ch.blocks.push(std::mem::take(&mut block));
                }
                block.heading = open && heading;
                space = false;
            } else if boundary || tag == "td" || tag == "th" {
                space = true;
            }
            if open {
                if let Some(id) = id {
                    ch.anchors
                        .insert(id.into(), (ch.blocks.len(), block.text.len()));
                }
                if tag == "li" {
                    block.text.push('•');
                    space = true;
                }
                if tag == "img"
                    && let Some(alt) = alt.filter(|s| !s.trim().is_empty())
                {
                    if space && !block.text.is_empty() {
                        block.text.push(' ');
                    }
                    // Keep the original alt text for search and saved byte
                    // positions. The reflow replaces this range with the image.
                    let start = block.text.len();
                    block.text.push_str(&clean(alt));
                    if let Some(fig) = figure {
                        fig.bytes = start..block.text.len();
                    }
                    space = true;
                }
            }
            if matches!(tag, "b" | "strong") {
                if open {
                    bold += 1;
                } else {
                    bold -= 1;
                }
            }
            if matches!(tag, "em" | "i" | "cite") {
                if open {
                    italic += 1;
                } else {
                    italic -= 1;
                }
            }
        } else if skipped == 0
            && let Token::Text(text) = token
        {
            let start = block.text.len();
            for c in text.chars() {
                if c.is_whitespace() {
                    space = true;
                } else if !c.is_control() {
                    if space && !block.text.is_empty() {
                        block.text.push(' ');
                    }
                    space = false;
                    block.text.push(c);
                }
            }
            if (bold > 0 || italic > 0) && start < block.text.len() {
                block.emphasis.push((start..block.text.len(), bold > 0));
            }
        }
    }
    if !block.text.is_empty() {
        ch.blocks.push(block);
    }
    if ch.title.is_empty()
        && let Some(b) = ch.blocks.iter().find(|b| b.heading)
    {
        ch.title = b.text.clone();
    }
    ch
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use zip::write::SimpleFileOptions;

    #[test]
    fn epub2_ncx_fragments_survive_xhtml_empty_elements_and_spine_order() -> Result<()> {
        let mut bytes = Cursor::new(Vec::new());
        let mut zip = zip::ZipWriter::new(&mut bytes);
        for (path, content) in [
            (
                "META-INF/container.xml",
                r#"<container><rootfiles><rootfile full-path="OPS/package.opf"/></rootfiles></container>"#,
            ),
            (
                "OPS/package.opf",
                r#"<package><metadata><title>Two Sections</title></metadata><manifest><item id="second" href="end.xhtml" media-type="application/xhtml+xml"/><item id="first" href="a%20b.xhtml" media-type="application/xhtml+xml"/><item id="toc" href="nav/toc.ncx" media-type="application/x-dtbncx+xml"/></manifest><spine toc="toc"><itemref idref="first"/><itemref idref="second"/></spine></package>"#,
            ),
            (
                "OPS/nav/toc.ncx",
                r#"<ncx><navMap><navPoint><navLabel><text>Second paragraph</text></navLabel><content src="../a%20b.xhtml#next"/></navPoint></navMap></ncx>"#,
            ),
            (
                "OPS/a b.xhtml",
                r#"<html><head><script src="unused.js"/></head><body><p>Read <em>this</em>.</p><p id="next"><span id="empty"/>Keep reading.</p></body></html>"#,
            ),
            (
                "OPS/end.xhtml",
                "<html><body><h1>End</h1><p>Last words.</p></body></html>",
            ),
        ] {
            zip.start_file(path, SimpleFileOptions::default())?;
            zip.write_all(content.as_bytes())?;
        }
        zip.finish()?;
        bytes.set_position(0);
        let book = Book::epub(bytes, true, false)?;
        assert_eq!(book.chapters.len(), 2);
        let b = &book.chapters[0].blocks[0];
        assert_eq!(b.text, "Read this.");
        let em = &b.emphasis[0].0;
        assert_eq!(b.text[em.clone()].trim(), "this");
        let (name, pos) = &book.toc[0];
        assert_eq!(name, "Second paragraph");
        assert_eq!(
            book.chapters[pos.chapter].blocks[pos.block].text,
            "Keep reading."
        );
        assert_eq!(book.chapters[1].blocks.last().unwrap().text, "Last words.");
        Ok(())
    }
    #[test]
    fn plates_preserve_text_positions_and_page_turns() -> Result<()> {
        use crate::flow::{Flow, Spacing};
        let mut bytes = Cursor::new(Vec::new());
        let mut zip = zip::ZipWriter::new(&mut bytes);
        for (path, content) in [
            (
                "META-INF/container.xml",
                r#"<container><rootfile full-path="OPS/package.opf"/></container>"#,
            ),
            (
                "OPS/package.opf",
                r#"<package><metadata><title>Illustrated</title></metadata><manifest>
                <item id="a" href="text/plate.xhtml" media-type="application/xhtml+xml"/>
                <item id="b" href="text/story.xhtml" media-type="application/xhtml+xml"/>
                </manifest><spine><itemref idref="a"/><itemref idref="b"/></spine></package>"#,
            ),
            (
                "OPS/text/plate.xhtml",
                r#"<html xmlns:xlink="http://www.w3.org/1999/xlink"><body>
                <svg><image xlink:href="../art/a%20map.svg"/></svg></body></html>"#,
            ),
            (
                "OPS/text/story.xhtml",
                r#"<html><body><p>Before <img src="../art/a%20map.svg" alt="map"/> after.</p>
                <img src="../art/a%20map.svg"/><img src="../art/a%20map.svg"/>
                <p>Across the river.</p><img src="https://example.org/tracker.png"/></body></html>"#,
            ),
            (
                "OPS/art/a map.svg",
                r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 110"><rect width="200" height="110"/></svg>"#,
            ),
        ] {
            zip.start_file(path, SimpleFileOptions::default())?;
            zip.write_all(content.as_bytes())?;
        }
        zip.finish()?;
        let book = Book::epub(bytes, true, false)?;
        assert!(book.illustration(0, 0).is_some());
        let ch = &book.chapters[1];
        assert_eq!(ch.blocks[0].text, "Before map after.");
        assert_eq!(book.dimensions(&ch.images[0]), Some((200, 110)));
        let old = Position {
            block: 1,
            byte: 7,
            ..Position::default()
        };
        assert_eq!(book.restored(old).chapter, 1);
        assert_eq!(book.stored(book.restored(old)), old);

        // Two unlabelled images at the same text offset must still be
        // separately reachable and bookmarkable, even one row at a time.
        let flow = Flow::new(&book, 1, 48, 1, Spacing::default());
        let mut seen = Vec::new();
        for &line in &flow.pages {
            let pos = flow.position(line);
            assert_eq!(flow.line(book.restored(book.stored(pos))), line);
            if let Some(index) = pos.image {
                assert!(book.illustration(1, index).is_some());
                seen.push(index);
            }
        }
        assert_eq!(seen, [0, 1, 2]);
        Ok(())
    }
}
