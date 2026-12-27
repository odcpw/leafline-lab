//! Background discovery is limited to the configured book folders. Keep the
//! database on the UI thread. Readers and thumbnails are dropped between books.
use crate::app::{Msg, Reader};
use crate::backend::literal;
use crate::book::{Book, Position, SAMPLE};
use crate::panel::{Entry, Kind, Target, excerpt};
use crate::store::{METADATA_VERSION, Metadata, ShelfItem, file_stamp};
use anyhow::Result;
use f_suite_ui::terminal::{Cmd, Modifiers};
use std::collections::BTreeSet;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

pub const COLLECTIONS: [&str; 5] = [
    "All books",
    "Continue",
    "Recently added",
    "Unread",
    "Finished",
];

fn catalogue_folder() -> Option<PathBuf> {
    dirs::data_local_dir()
        .and_then(|root| std::fs::read_to_string(root.join("fannasarchive/library-root.txt")).ok())
        .map(|s| PathBuf::from(s.trim_end_matches(['\r', '\n'])))
        .filter(|p| p.is_absolute() && p.parent().is_some())
        .or_else(|| {
            dirs::download_dir()
                .or_else(|| dirs::home_dir().map(|p| p.join("Downloads")))
                .map(|p| p.join("fannasarchive"))
        })
}

fn discover(dir: &Path, plain: bool, depth: usize, files: &mut BTreeSet<String>) {
    if depth > 20 || dir.is_symlink() {
        return;
    }
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        if entry.file_name().as_encoded_bytes().starts_with(b".") {
            continue;
        }
        let path = entry.path();
        let Ok(kind) = entry.file_type() else {
            continue;
        };
        if kind.is_dir() {
            discover(&path, plain, depth + 1, files);
        }
        if kind.is_file()
            && path.extension().is_some_and(|ext| {
                ext.eq_ignore_ascii_case("epub") || (plain && ext.eq_ignore_ascii_case("txt"))
            })
            && let Ok(s) = crate::app::file_key(&path)
        {
            files.insert(s);
        }
    }
}

impl Reader {
    pub fn scan(&mut self) -> Result<Cmd<Msg>> {
        if self.scanning {
            self.rescan = true;
            return Ok(Cmd::none());
        }
        self.rescan = false;
        let mut roots = self.db.roots()?;
        let catalogue = if self.db.preference("catalogue", 1)? != 0 {
            catalogue_folder()
        } else {
            None
        };
        self.watch_roots = Arc::new(roots.iter().chain(catalogue.iter()).cloned().collect());
        let rows = self.db.records()?;
        self.scanning = true;
        Ok(Cmd::task(move || {
            let mut files = BTreeSet::new();
            for root in roots.drain(..) {
                discover(&root, true, 0, &mut files);
            }
            if let Some(root) = catalogue {
                discover(&root, false, 0, &mut files);
            }
            for row in &rows {
                if row.digest.is_empty() && Path::new(&row.path).is_file() {
                    files.insert(row.path.clone());
                } else if !row.stamp.starts_with(METADATA_VERSION)
                    && !row.hidden
                    && crate::book::needs_metadata(&row.title, &row.author)
                    && file_stamp(&row.path)
                        .as_deref()
                        .and_then(|s| s.strip_prefix(METADATA_VERSION))
                        == Some(row.stamp.as_str())
                {
                    // A previously opened standalone file can be outside watched folders.
                    files.insert(row.path.clone());
                } else if files.contains(&row.path)
                    && let Some(stamp) = file_stamp(&row.path)
                    && (stamp == row.stamp
                        || stamp.strip_prefix(METADATA_VERSION) == Some(row.stamp.as_str()))
                {
                    files.remove(&row.path);
                }
            }
            let mut books = Vec::new();
            let mut skipped = 0;
            for path in files {
                match Book::open(&path) {
                    Ok(book) => books.push(Metadata::new(&path, &book)),
                    Err(_) => skipped += 1,
                }
            }
            Msg::Scanned(books, skipped)
        }))
    }
    pub fn update_shelf(&mut self, results: Vec<Metadata>, skipped: usize) -> Result<()> {
        self.scanning = false;
        if results.is_empty() && skipped == 0 {
            return Ok(());
        }
        let count = results.len();
        let ids = self.db.index(&results, false)?;
        for (meta, id) in results.iter().zip(ids) {
            if id == self.key {
                self.last_dir = Path::new(&meta.path)
                    .parent()
                    .unwrap_or(Path::new("."))
                    .to_owned();
            }
        }
        self.db.publish()?;
        self.refresh_shelf()?;
        if self.panel.as_ref().is_some_and(|p| p.kind == Kind::Shelf) {
            self.note = format!("{count} indexed · {skipped} unreadable");
        }
        Ok(())
    }
    pub fn refresh_shelf(&mut self) -> Result<()> {
        if let Some(panel) = &mut self.panel
            && panel.kind == Kind::Shelf
        {
            let selected = panel.selected_item().and_then(|e| match &e.target {
                Target::Book(id) => Some(id.clone()),
                _ => None,
            });
            let rows = self.db.shelf()?;
            self.shelf_rows = rows.iter().map(|r| (r.key.clone(), r.clone())).collect();
            panel
                .chosen
                .keys
                .retain(|id| self.shelf_rows.contains_key(id));
            self.previous_click = None;
            panel.shelf(rows);
            panel.refresh(&self.book);
            if let Some(id) = selected
                && let Some(i) = panel
                    .visible
                    .iter()
                    .position(|i| matches!(&panel.items[*i].target,Target::Book(key) if *key==id))
            {
                panel.selected = i;
            }
        }
        Ok(())
    }
    pub fn shelf_click(&mut self, row: usize, modifiers: Modifiers, right: bool) {
        let Some(panel) = &mut self.panel else {
            return;
        };
        let Some(&idx) = panel.visible.get(row) else {
            return;
        };
        panel.selected = row;
        let Target::Book(key) = &panel.items[idx].target else {
            return;
        };
        if right && panel.chosen.keys.contains(key) {
            return;
        }
        let keys = panel
            .visible
            .iter()
            .filter_map(|i| match &panel.items[*i].target {
                Target::Book(id) => Some(id.as_str()),
                _ => None,
            });
        panel.chosen.click(
            keys,
            key,
            if right { Modifiers::empty() } else { modifiers },
        );
    }
    pub fn chosen_books(&self) -> Vec<ShelfItem> {
        let Some(panel) = &self.panel else {
            return Vec::new();
        };
        if panel.kind != Kind::Shelf {
            return Vec::new();
        }
        if !panel.chosen.keys.is_empty() {
            panel
                .visible
                .iter()
                .filter_map(|i| match &panel.items[*i].target {
                    Target::Book(key) if panel.chosen.keys.contains(key) => {
                        self.shelf_rows.get(key).cloned()
                    }
                    _ => None,
                })
                .collect()
        } else if let Some(Target::Book(id)) = panel.selected_item().map(|e| &e.target) {
            self.shelf_rows.get(id).cloned().into_iter().collect()
        } else {
            vec![]
        }
    }
    pub fn search_shelf(&mut self) -> Result<Cmd<Msg>> {
        let panel = self.panel.as_mut().unwrap();
        let text = panel.query.trim().to_string();
        panel.items.clear();
        panel.refresh(&self.book);
        let cancel = self.search_generation.clone();
        let generation = cancel.fetch_add(1, Ordering::Relaxed) + 1;
        if text.is_empty() {
            self.note.clear();
            return Ok(Cmd::none());
        }
        self.note = "Searching your shelf…".into();
        let rows = self.search_scope.clone();
        Ok(Cmd::task(move || {
            for _ in 0..7 {
                if cancel.load(Ordering::Relaxed) != generation {
                    return Msg::LibraryMatches(generation, Vec::new());
                }
                std::thread::sleep(Duration::from_millis(30));
            }
            let items = search(&text, &rows, cancel, generation);
            Msg::LibraryMatches(generation, items)
        }))
    }
    pub fn search_finished(&mut self, generation: u64, items: Vec<Entry>) {
        if let Some(panel) = &mut self.panel
            && panel.kind == Kind::LibrarySearch
            && self.search_generation.load(Ordering::Relaxed) == generation
        {
            panel.capped = items.len() >= 500;
            panel.items = items;
            panel.refresh(&self.book);
            self.note.clear();
        }
    }
}
fn search(text: &str, rows: &[ShelfItem], cancel: Arc<AtomicU64>, generation: u64) -> Vec<Entry> {
    let mut items = vec![];
    let Some(re) = literal(text) else {
        return items;
    };
    for row in rows {
        if cancel.load(Ordering::Relaxed) != generation {
            break;
        }
        if row.path != SAMPLE && !Path::new(&row.path).is_file() {
            continue;
        }
        let Ok(book) = Book::searchable(&row.path) else {
            continue;
        };
        #[cfg(feature = "frankensuite")]
        let candidates = book.candidates(text);
        for (chapter, ch) in book.chapters.iter().enumerate() {
            if cancel.load(Ordering::Relaxed) != generation {
                return vec![];
            }
            for (block, b) in ch.blocks.iter().enumerate() {
                #[cfg(feature = "frankensuite")]
                if !candidates.includes(chapter, block) {
                    continue;
                }
                for m in re.find_iter(&b.text) {
                    items.push(Entry::new(
                        excerpt(&b.text, m.start()),
                        format!("{} · {}", book.title, ch.title),
                        Target::LibraryMatch(
                            row.path.clone(),
                            Position {
                                chapter,
                                block,
                                byte: m.start(),
                                image: None,
                            },
                            m.end(),
                        ),
                    ));
                    if items.len() == 500 {
                        return items;
                    }
                }
            }
        }
    }
    items
}

use f_suite_ui::terminal::runtime::subscription::{StopSignal, Subscription};
use notify::{RecursiveMode, Watcher};
use std::sync::mpsc::{self, Sender};

pub struct FolderWatch(pub Arc<Vec<PathBuf>>);

impl Subscription<Msg> for FolderWatch {
    fn id(&self) -> u64 {
        use std::hash::{DefaultHasher, Hash, Hasher};
        let mut hasher = DefaultHasher::new();
        self.0.hash(&mut hasher);
        hasher.finish().max(2)
    }
    fn run(&self, sender: Sender<Msg>, stop: StopSignal) {
        // Coalesce a batch of moves or a final rename of a completed download.
        let (changed, events) = mpsc::sync_channel(1);
        let Ok(mut watcher) = notify::RecommendedWatcher::new(
            move |event: notify::Result<notify::Event>| {
                if let Ok(event) = event
                    && !matches!(event.kind, notify::EventKind::Access(_))
                    && event.paths.iter().any(|path| {
                        path.is_dir()
                            || path.extension().is_some_and(|e| {
                                e.eq_ignore_ascii_case("epub") || e.eq_ignore_ascii_case("txt")
                            })
                    })
                {
                    let _ = changed.try_send(Instant::now());
                }
            },
            notify::Config::default().with_follow_symlinks(false),
        ) else {
            return;
        };
        // The catalogue may create its download folder on the first download.
        // Attach when it appears, without monitoring the home directory.
        let mut attached = BTreeSet::new();
        let mut checked = None;
        while !stop.is_stopped() {
            let mut appeared = false;
            if checked.is_none_or(|last: Instant| last.elapsed() >= Duration::from_secs(3)) {
                for dir in self.0.iter() {
                    if !dir.is_dir() || dir.is_symlink() {
                        if attached.remove(dir) {
                            let _ = watcher.unwatch(dir);
                        }
                    } else if !attached.contains(dir)
                        && watcher.watch(dir, RecursiveMode::Recursive).is_ok()
                    {
                        attached.insert(dir.clone());
                        appeared |= checked.is_some();
                    }
                }
                checked = Some(Instant::now());
            }
            // Let the runtime cancel this subscription immediately on exit.
            // Count the polling interval toward the existing debounce window.
            let first_change = if appeared {
                Some(Instant::now())
            } else if stop.wait_timeout(Duration::from_millis(250)) {
                return;
            } else {
                events.try_recv().ok()
            };
            if let Some(at) = first_change {
                if stop.wait_timeout(Duration::from_millis(500).saturating_sub(at.elapsed())) {
                    return;
                }
                let _ = events.try_recv();
                if sender.send(Msg::Scan).is_err() {
                    return;
                }
            }
        }
    }
}
