// Reader-only metadata. Never change the text used for positions and fingerprints.
use super::clean;
use crate::backend::{gutenberg, strip_tags, weak_id};
use std::path::Path;

pub(super) fn unknown(value: &str) -> bool {
    matches!(
        value.trim().to_ascii_lowercase().as_str(),
        "" | "unknown"
            | "unknown author"
            | "unknown title"
            | "author unknown"
            | "untitled"
            | "untitled book"
            | "untitled document"
            | "no title"
            | "no author"
            | "n/a"
            | "none"
            | "null"
            | "-"
    )
}

pub(super) fn weak_title(value: &str) -> bool {
    // Legacy text-file IDs such as pandp12. Keep numeric titles like 1984.
    unknown(value) || weak_id(value) || value.to_ascii_lowercase().ends_with(".txt")
}

fn same(a: &str, b: &str) -> bool {
    let key = |s: &str| {
        s.chars()
            .filter(|c| c.is_alphanumeric())
            .flat_map(char::to_lowercase)
            .collect::<String>()
    };
    key(a) == key(b)
}

// A filename split or an unlabelled byline needs stronger evidence than an
// explicit Author field. Avoid mistaking prose and version numbers for names.
fn plausible_name(value: &str) -> bool {
    let count = value.split_whitespace().count();
    (2..=7).contains(&count)
        && !unknown(value)
        && value
            .chars()
            .all(|c| c.is_alphabetic() || " .,’'-".contains(c))
        && !value.to_lowercase().split_whitespace().any(|w| {
            matches!(
                w,
                "and" | "the" | "of" | "in" | "a" | "volume" | "book" | "chapter" | "part"
            )
        })
}

fn filename(path: &Path, title: &str, author: &str) -> (String, String) {
    let stem = path.file_stem().unwrap_or_default().to_string_lossy();
    let stem = clean(&stem.replace('_', " "));
    let mut name = stem.trim();
    if let Some((id, rest)) = name.split_once('-')
        && id.parse::<u32>().is_ok()
        && !rest.starts_with(' ')
        && (path.parent().is_some_and(|p| p.ends_with("firc/inbox"))
            || (id.len() >= 6 && rest.contains(" - ")))
    {
        name = rest;
    }
    let name = strip_tags(name);
    let name = name.trim();
    for sep in [" - ", " – ", " — "] {
        if let Some((left, right)) = name.split_once(sep) {
            let (left, right) = (left.trim(), right.trim());
            if same(left, title)
                || same(right, author)
                || (!plausible_name(left) && plausible_name(right))
            {
                if plausible_name(right) && !left.is_empty() {
                    return (left.into(), right.into());
                }
            } else if plausible_name(left) && !right.is_empty() {
                return (right.into(), left.into());
            }
        }
    }
    if let Some((work, writer)) = name.rsplit_once(" by ")
        && plausible_name(writer)
    {
        return (work.into(), writer.into());
    }
    (name.into(), String::new())
}

fn front<'a>(lines: impl Iterator<Item = &'a str>) -> (String, String) {
    let mut title = String::new();
    let mut author = String::new();
    let mut byline = None;
    let mut previous = String::new();
    let mut budget = 16384usize;
    for (i, raw) in lines.take(64).filter(|s| !s.trim().is_empty()).enumerate() {
        let Some(left) = budget.checked_sub(raw.len()) else {
            break;
        };
        budget = left;
        if raw.len() > 512 {
            previous.clear();
            continue;
        }
        let line = clean(raw);
        if line.starts_with("*** START") {
            break;
        }
        if let Some((key, value)) = line.split_once(':') {
            let value = value.trim();
            if !unknown(value) {
                match key.trim().to_ascii_lowercase().as_str() {
                    "title" if title.is_empty() && !weak_title(value) => title = value.into(),
                    "author" if author.is_empty() => author = value.into(),
                    _ => {}
                }
            }
        }
        if !title.is_empty() && !author.is_empty() {
            break;
        }
        if i < 6
            && let Some((work, writer)) = gutenberg(&line)
        {
            byline = Some((work.trim().into(), writer.trim().into()));
        } else if i < 4
            && byline.is_none()
            && line.get(..3).is_some_and(|s| s.eq_ignore_ascii_case("by "))
            && plausible_name(&line[3..])
            && !previous.is_empty()
            && previous.len() <= 150
            && !previous.ends_with(['.', ':', '!', '?'])
            && !previous.to_ascii_lowercase().starts_with("chapter ")
        {
            byline = Some((previous, line[3..].into()));
        }
        previous = line;
    }
    if let Some(pair) = byline {
        fill(&mut title, &mut author, pair)
    }
    (title, author)
}

// Don't attach a guessed author to a different work (e.g. a series advert).
fn fill(title: &mut String, author: &mut String, (work, writer): (String, String)) {
    if author.is_empty() && (title.is_empty() || work.is_empty() || same(title, &work)) {
        *author = writer;
    }
    if title.is_empty() {
        *title = work;
    }
}

pub(super) fn resolve<'a>(
    path: &Path,
    mut title: String,
    mut author: String,
    lines: impl Iterator<Item = &'a str>,
) -> (String, String) {
    if title.is_empty() || author.is_empty() {
        fill(&mut title, &mut author, front(lines));
    }
    if title.is_empty() || author.is_empty() {
        let pair = filename(path, &title, &author);
        fill(&mut title, &mut author, pair);
    }
    if title.is_empty() {
        title = "Untitled book".into()
    }
    (title, author)
}
