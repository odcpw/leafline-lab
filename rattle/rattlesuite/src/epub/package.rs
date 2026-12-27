//! OCF rootfile selection, OPF package and jacket discovery.
use super::{MAX_LINKS, PATH_LIMIT, Source, diagnostic, end_of, has, metadata, words};
use crate::model::Book;
use crate::paths::resolve;
use crate::xml::{Event, attr, local};
use std::collections::BTreeMap;

pub(super) struct Item {
    pub path: String,
    pub mime: String,
}

impl Item {
    pub fn is_text(&self) -> bool {
        matches!(
            self.mime.as_str(),
            "application/xhtml+xml" | "text/html" | "application/xml" | "text/xml"
        )
    }
}

#[derive(Default)]
pub(super) struct Package {
    pub items: BTreeMap<String, Item>,
    pub spine: Vec<String>,
    pub nav: String,
    pub ncx: String,
    cover_image: String,
    cover_id: String,
    guide_cover: String,
    toc_id: String,
}

fn rootfile(src: &mut Source<'_>) -> Result<String, String> {
    let events = src.required("META-INF/container.xml", "container")?;
    for event in &events {
        if let Event::Open(tag, attrs) = event {
            if local(tag) != "rootfile" {
                continue;
            }
            let mime = attr(attrs, "media-type");
            if !mime.is_empty() && !mime.eq_ignore_ascii_case("application/oebps-package+xml") {
                continue;
            }
            // OCF full-path is a root-relative ZIP name, not an OPF-relative URL.
            // Prefer its literal spelling (including a possible '%' in a name).
            let path = attr(attrs, "full-path");
            if path.is_empty() || path.len() > PATH_LIMIT {
                return Err("EPUB container has an invalid package path".to_string());
            }
            if src.archive.contains(path) {
                return Ok(path.to_string());
            }
            return resolve("container.xml", path)
                .ok_or_else(|| "EPUB container needs a local package path".to_string());
        }
    }
    Err("EPUB container has no package".to_string())
}

struct Element<'a> {
    name: &'a str,
    attrs: &'a [(String, String)],
    body: &'a [Event],
}

// Only interpret direct children of an OPF section. A metadata extension or
// fallback subtree containing its own <item> must not alter the reading order.
fn children(events: &[Event]) -> Vec<Element<'_>> {
    let mut out = Vec::new();
    let mut i = 0usize;
    while i < events.len() {
        if let Event::Open(tag, attrs) = &events[i] {
            let end = end_of(events, i);
            out.push(Element {
                name: local(tag),
                attrs,
                body: &events[i + 1..end],
            });
            i = end;
        }
        i += 1;
    }
    out
}

fn fields(section: &Element<'_>, pkg: &mut Package, book: &mut Book) -> Result<(), String> {
    for field in children(section.body) {
        match field.name {
            "title" => {
                if book.title.is_empty() {
                    let title = words(field.body);
                    if !metadata::weak_title(&title) {
                        book.title = title;
                    }
                }
            }
            "creator" => {
                let author = words(field.body);
                if !metadata::unknown(&author) {
                    if !book.author.is_empty() {
                        book.author.push_str(", ");
                    }
                    book.author.push_str(&author);
                }
            }
            "description" => {
                if book.description.is_empty() {
                    book.description = metadata::description(&words(field.body));
                }
            }
            "meta" => {
                if attr(field.attrs, "name").eq_ignore_ascii_case("cover")
                    && pkg.cover_id.is_empty()
                {
                    pkg.cover_id = attr(field.attrs, "content").to_string();
                }
            }
            _ => {}
        }
        if book.title.len() + book.author.len() > 65_536 {
            return Err("EPUB title or author exceeds the reading limit".to_string());
        }
    }
    Ok(())
}

fn manifest(section: &Element<'_>, base: &str, pkg: &mut Package) -> Result<(), String> {
    for entry in children(section.body) {
        if entry.name != "item" {
            continue;
        }
        let id = attr(entry.attrs, "id");
        let href = attr(entry.attrs, "href");
        if id.is_empty() || id.len() > PATH_LIMIT {
            return Err("Invalid or missing EPUB manifest id".to_string());
        }
        if pkg.items.len() >= MAX_LINKS {
            return Err("Too many EPUB manifest items".to_string());
        }
        // Non-local manifest items (for instance a remote font) are harmless
        // unless a spine reference requires one. Never dereference them.
        let path = if href.is_empty() || href.starts_with('#') || href.len() > PATH_LIMIT {
            String::new()
        } else {
            resolve(base, href).unwrap_or_default()
        };
        if path.len() > PATH_LIMIT {
            return Err("EPUB manifest path is too long".to_string());
        }
        let props = attr(entry.attrs, "properties");
        let mime = attr(entry.attrs, "media-type").trim().to_ascii_lowercase();
        if pkg.nav.is_empty() && has(props, "nav") {
            pkg.nav = path.clone();
        }
        if pkg.ncx.is_empty() && (mime == "application/x-dtbncx+xml" || path.ends_with(".ncx")) {
            pkg.ncx = path.clone();
        }
        if pkg.cover_image.is_empty() && has(props, "cover-image") {
            pkg.cover_image = path.clone();
        }
        if pkg
            .items
            .insert(id.to_string(), Item { path, mime })
            .is_some()
        {
            return Err(format!("Duplicate EPUB manifest id {}", diagnostic(id)));
        }
    }
    Ok(())
}

fn spine(section: &Element<'_>, pkg: &mut Package) -> Result<(), String> {
    pkg.toc_id = attr(section.attrs, "toc").to_string();
    for entry in children(section.body) {
        if entry.name == "itemref" {
            let id = attr(entry.attrs, "idref");
            if id.is_empty() || id.len() > PATH_LIMIT {
                return Err("Spine item has no valid idref".to_string());
            }
            if pkg.spine.len() >= 8192 {
                return Err("Too many EPUB spine references".to_string());
            }
            pkg.spine.push(id.to_string());
        }
    }
    Ok(())
}

fn guide(section: &Element<'_>, base: &str, pkg: &mut Package) {
    for entry in children(section.body) {
        if entry.name == "reference" && has(attr(entry.attrs, "type"), "cover") {
            let href = attr(entry.attrs, "href");
            if !href.is_empty() && href.len() <= PATH_LIMIT {
                pkg.guide_cover = resolve(base, href).unwrap_or_default();
                break;
            }
        }
    }
}

fn jacket(src: &mut Source<'_>, pkg: &Package, path: &str) -> Result<Option<String>, String> {
    if path.is_empty() || !src.archive.contains(path) {
        return Ok(None);
    }
    // EPUB 2 guides often identify the XHTML page around the jacket.
    let suffix = path.to_ascii_lowercase();
    let wrapper = suffix.ends_with(".xhtml")
        || suffix.ends_with(".html")
        || suffix.ends_with(".htm")
        || pkg
            .items
            .values()
            .any(|item: &Item| item.path.as_str() == path && item.is_text());
    if !wrapper {
        return Ok(Some(path.to_string()));
    }
    for event in src.optional(path)? {
        if let Event::Open(tag, attrs) = event {
            let href = match local(&tag) {
                "img" => attr(&attrs, "src"),
                "image" => {
                    let mut link = "";
                    for (name, value) in &attrs {
                        if local(name) == "href" {
                            link = value.as_str();
                            break;
                        }
                    }
                    link
                }
                "object" if attr(&attrs, "type").starts_with("image/") => attr(&attrs, "data"),
                _ => "",
            };
            if href.is_empty() || href.len() > PATH_LIMIT {
                continue;
            }
            if let Some(target) = resolve(path, href) {
                if target.as_str() != path && src.archive.contains(&target) {
                    return Ok(Some(target));
                }
            }
        }
    }
    Ok(None)
}

pub(super) fn read(src: &mut Source<'_>, book: &mut Book) -> Result<Package, String> {
    let base = rootfile(src)?;
    let events = src.required(&base, "package")?;
    let roots = children(&events);
    let mut pkg = Package::default();
    let mut has_spine = false;
    for section in children(roots[0].body) {
        match section.name {
            "metadata" => fields(&section, &mut pkg, book)?,
            "manifest" => manifest(&section, &base, &mut pkg)?,
            "spine" => {
                if has_spine {
                    return Err("EPUB package has multiple spines".to_string());
                }
                has_spine = true;
                spine(&section, &mut pkg)?;
            }
            "guide" => guide(&section, &base, &mut pkg),
            _ => {}
        }
    }
    if pkg.spine.is_empty() {
        return Err("EPUB has no reading order".to_string());
    }
    if let Some(item) = pkg.items.get(&pkg.toc_id) {
        if !item.path.is_empty() && src.archive.contains(&item.path) {
            pkg.ncx = item.path.clone();
        }
    }
    let mut cover = jacket(src, &pkg, &pkg.cover_image)?;
    if cover.is_none() {
        if let Some(item) = pkg.items.get(&pkg.cover_id) {
            cover = jacket(src, &pkg, &item.path)?;
        }
    }
    if cover.is_none() {
        cover = jacket(src, &pkg, &pkg.guide_cover)?;
    }
    book.cover = cover.unwrap_or_default();
    Ok(pkg)
}
