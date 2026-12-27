//! Local file picker and bounded discovery of explicitly watched roots.
//! The picker never follows directory links from a listing. Rescans also
//! reject watched paths that have changed through symlink replacement.
use crate::catalog;
use crate::model::{Library, Mark, Mode, Screen};
use crate::store;
use std::fs;

const MAX_ENTRIES: usize = 8192;
const MAX_BOOKS: usize = 512;
const MAX_DEPTH: usize = 12;

fn files(dir: &str, remaining: &mut usize) -> Result<Vec<Mark>, String> {
    let entries = fs::read_dir(dir).map_err(|_| "Cannot read folder".to_string())?;
    let mut items = Vec::new();
    for entry in entries {
        if *remaining == 0 {
            break;
        }
        *remaining -= 1;
        let Ok(row) = entry else { continue };
        let Ok(name) = row.file_name().into_string() else { continue };
        if name.starts_with('.') || name.chars().any(|c| c.is_control()) {
            continue;
        }
        let Ok(kind) = row.file_type() else { continue };
        let label = if kind.is_dir() {
            format!("{name}/")
        } else {
            let lower = name.to_ascii_lowercase();
            if !kind.is_file() || !(lower.ends_with(".epub") || lower.ends_with(".txt")) {
                continue;
            }
            name
        };
        let path = row.path();
        let Some(path) = path.to_str() else { continue };
        if path.len() <= 4096 {
            items.push(Mark {
                text: label,
                note: path.to_string(),
                ..Mark::default()
            });
        }
    }
    items.sort_unstable_by(|a, b| {
        let ad = a.text.ends_with('/');
        let bd = b.text.ends_with('/');
        if ad == bd { a.text.cmp(&b.text) } else { bd.cmp(&ad) }
    });
    Ok(items)
}

pub fn browse(s: &mut Screen, lib: &Library, path: &str) -> Result<(), String> {
    let dir = catalog::canonical(path)?;
    let mut remaining = MAX_ENTRIES;
    let mut items = files(&dir, &mut remaining)?;
    if dir != "/" {
        let parent = dir.rsplit_once('/').map(|v| v.0).unwrap_or("");
        items.insert(0, Mark {
            text: "../".to_string(),
            note: if parent.is_empty() { "/".to_string() } else { parent.to_string() },
            ..Mark::default()
        });
    }
    s.from_shelf = s.mode == Mode::Shelf || s.from_shelf;
    s.mode = Mode::Browse;
    s.folder = dir;
    s.items = items;
    s.selected = 0;
    s.query.clear();
    s.message.clear();
    if remaining == 0 {
        s.message = "Folder listing limit reached".to_string();
    } else if lib.watched.contains(&s.folder) {
        s.message = "Watching · w Stop watching · Ctrl+L Enter path".to_string();
    }
    Ok(())
}

pub fn scan(lib: &mut Library) -> String {
    if lib.watched.is_empty() {
        return "No watched folders · o Browse · w Watch folder".to_string();
    }
    let mut stack = Vec::new();
    for dir in &lib.watched {
        stack.push((dir.clone(), 0usize));
    }
    let mut remaining = MAX_ENTRIES;
    let mut indexed = 0;
    let mut skipped = 0;
    while let Some((dir, depth)) = stack.pop() {
        if catalog::canonical(&dir).ok().as_ref() != Some(&dir) {
            skipped += 1;
            continue;
        }
        let Ok(items) = files(&dir, &mut remaining) else {
            skipped += 1;
            continue;
        };
        for item in items {
            if item.text.ends_with('/') {
                if depth < MAX_DEPTH {
                    stack.push((item.note, depth + 1));
                } else {
                    skipped += 1;
                }
            } else if !lib.entries.iter().any(|e| e.path == item.note) {
                if indexed + skipped >= MAX_BOOKS {
                    return format!("{indexed} indexed · scan limit reached");
                }
                if let Ok(opened) = catalog::open(&item.note) {
                    store::discover(lib, &item.note, &opened.book);
                    indexed += 1;
                } else {
                    skipped += 1;
                }
            }
        }
        if remaining == 0 {
            return format!("{indexed} indexed · scan limit reached");
        }
    }
    format!("{indexed} indexed · {skipped} skipped")
}

pub fn toggle(s: &mut Screen, lib: &mut Library) {
    if let Some(i) = lib.watched.iter().position(|d| *d == s.folder) {
        lib.watched.remove(i);
        s.message = "Stopped watching folder".to_string();
    } else if lib.watched.len() >= 128 {
        s.message = "Watched folder limit reached".to_string();
    } else {
        lib.watched.push(s.folder.clone());
        s.message = format!("Watching · {}", scan(lib));
    }
}
