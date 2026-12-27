use crate::book::{Book, Position};
use anyhow::{Context, Result, ensure};
#[cfg(feature = "original")]
mod sqlite;
#[cfg(feature = "frankensuite")]
use fsqlite::{AsyncConnection, Row, SqliteValue as V};
#[cfg(feature = "original")]
use sqlite::{Connection as AsyncConnection, Row, Value as V};
use std::cell::RefCell;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

pub struct Store {
    #[cfg(not(feature = "shelf"))]
    connection: AsyncConnection,
    #[cfg(feature = "shelf")]
    connection: rsuite_shelf::Shelf,
    progress: PathBuf,
    exported: RefCell<Option<BTreeMap<String, usize>>>,
    saved: RefCell<Option<(String, u8)>>,
}

#[derive(Clone, Debug)]
pub struct Annotation {
    pub pos: Position,
    pub end: usize,
    pub note: String,
}

#[derive(Clone, Debug)]
pub struct Metadata {
    pub path: String,
    pub title: String,
    pub author: String,
    pub digest: String,
    pub stamp: String,
    pub start: Position,
}
// Include the resolver version so an old guess is only reconsidered once.
pub const METADATA_VERSION: &str = "v2:";
pub fn file_stamp(file: &str) -> Option<String> {
    let stat = std::fs::metadata(file).ok()?;
    let modified = stat.modified().ok()?.duration_since(UNIX_EPOCH).ok()?;
    Some(format!(
        "{METADATA_VERSION}{}-{}",
        stat.len(),
        modified.as_nanos()
    ))
}

impl Metadata {
    pub fn new(path: &str, book: &Book) -> Self {
        let digest = book.fingerprint();
        if let Some(cover) = &book.cover
            && let Some(path) = thumbnail(&digest)
        {
            let _ = cover.cache_thumbnail(&path);
        }
        Self {
            path: path.to_owned(),
            title: book.title.clone(),
            author: book.author.clone(),
            digest,
            stamp: file_stamp(path).unwrap_or_default(),
            start: book.stored(book.start),
        }
    }
}
pub fn thumbnail(digest: &str) -> Option<PathBuf> {
    if digest.len() != 64 || !digest.chars().all(|c| c.is_ascii_hexdigit()) {
        return None;
    }
    Some(
        dirs::cache_dir()?
            .join("febookreader/shelf")
            .join(format!("{digest}.png")),
    )
}

#[derive(Clone)]
pub struct ShelfItem {
    pub key: String,
    pub path: String,
    pub digest: String,
    pub stamp: String,
    pub added: usize,
    pub hidden: bool,
    pub finished: bool,
    pub title: String,
    pub author: String,
    pub percent: usize,
}

#[cfg(not(feature = "shelf"))]
fn s(row: &Row, i: usize) -> Result<String> {
    Ok(row
        .get(i)
        .and_then(V::as_text)
        .context("Invalid text in reader database")?
        .into())
}
#[cfg(not(feature = "shelf"))]
fn n(row: &Row, i: usize) -> Result<usize> {
    Ok(row
        .get(i)
        .and_then(V::as_integer)
        .context("Invalid number in reader database")?
        .max(0) as usize)
}
#[cfg(not(feature = "shelf"))]
fn position(row: &Row) -> Result<Position> {
    Ok(Position {
        chapter: n(row, 0)?,
        block: n(row, 1)?,
        byte: n(row, 2)?,
        image: None,
    })
}
#[cfg(not(feature = "shelf"))]
fn values(key: &str, pos: Position) -> [V; 4] {
    [
        key.into(),
        (pos.chapter as i64).into(),
        (pos.block as i64).into(),
        (pos.byte as i64).into(),
    ]
}
#[cfg(not(feature = "shelf"))]
fn now() -> V {
    (SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_micros() as i64)
        .into()
}
impl Store {
    pub fn open(path: &Path) -> Result<Self> {
        let dir = path.parent().context("Missing database directory")?;
        #[cfg(feature = "shelf")]
        let db = rsuite_shelf::Shelf::open(dir)?;
        #[cfg(not(feature = "shelf"))]
        let db = {
            std::fs::create_dir_all(dir)?;
            let db = AsyncConnection::open_sync(
                path.to_str()
                    .context("Database path is not UTF-8")?
                    .to_owned(),
            )?;
            // Initialize the whole schema with a single durable commit.
            db.execute_batch_sync("PRAGMA busy_timeout=3000;
            BEGIN;
            CREATE TABLE IF NOT EXISTS books(path TEXT PRIMARY KEY, title TEXT NOT NULL, author TEXT NOT NULL, chapter INTEGER NOT NULL, block INTEGER NOT NULL, offset INTEGER NOT NULL, percent INTEGER NOT NULL, opened INTEGER NOT NULL);
            CREATE TABLE IF NOT EXISTS marks(path TEXT NOT NULL, chapter INTEGER NOT NULL, block INTEGER NOT NULL, offset INTEGER NOT NULL, PRIMARY KEY(path,chapter,block,offset));
            CREATE TABLE IF NOT EXISTS locations(id TEXT PRIMARY KEY, file TEXT NOT NULL, digest TEXT NOT NULL, added INTEGER NOT NULL, hidden INTEGER NOT NULL, finished INTEGER NOT NULL, stamp TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS annotations(path TEXT NOT NULL, chapter INTEGER NOT NULL, block INTEGER NOT NULL, offset INTEGER NOT NULL, last_byte INTEGER NOT NULL, note TEXT NOT NULL, PRIMARY KEY(path,chapter,block,offset));
            CREATE TABLE IF NOT EXISTS folders(path TEXT PRIMARY KEY);
            CREATE TABLE IF NOT EXISTS preferences(name TEXT PRIMARY KEY, value INTEGER NOT NULL);
            COMMIT;")?;
            db
        };
        Ok(Self {
            connection: db,
            progress: dir.join("progress.json"),
            exported: Default::default(),
            saved: Default::default(),
        })
    }
    // Keep the original primary key as a stable ID. Old installations continue
    // matching by path until their chapter fingerprint has been backfilled.
    #[cfg(not(feature = "shelf"))]
    pub fn records(&self) -> Result<Vec<ShelfItem>> {
        let mut locations = BTreeMap::new();
        for r in self
            .connection
            .query_sync("SELECT id,file,digest,added,hidden,finished,stamp FROM locations")?
        {
            locations.insert(s(&r, 0)?, r);
        }
        self.connection
            .query_sync(
                "SELECT path,title,author,percent,opened FROM books ORDER BY opened DESC,title",
            )?
            .iter()
            .map(|r| {
                let key = s(r, 0)?;
                let mut item = ShelfItem {
                    path: key.clone(),
                    digest: String::new(),
                    stamp: String::new(),
                    added: n(r, 4)?,
                    hidden: false,
                    finished: false,
                    key,
                    title: s(r, 1)?,
                    author: s(r, 2)?,
                    percent: n(r, 3)?,
                };
                if let Some(location) = locations.get(&item.key) {
                    item.path = s(location, 1)?;
                    item.digest = s(location, 2)?;
                    item.added = n(location, 3)?;
                    item.hidden = n(location, 4)? != 0;
                    item.finished = n(location, 5)? != 0;
                    item.stamp = s(location, 6)?;
                    if item.finished {
                        item.percent = 100;
                    }
                }
                Ok(item)
            })
            .collect()
    }
    pub fn shelf(&self) -> Result<Vec<ShelfItem>> {
        Ok(self.records()?.into_iter().filter(|r| !r.hidden).collect())
    }

    pub fn publish(&self) -> Result<()> {
        let export: BTreeMap<_, _> = self
            .shelf()?
            .into_iter()
            .filter(|r| Path::new(&r.path).is_absolute())
            .map(|r| (r.path, r.percent))
            .collect();
        if self.exported.borrow().as_ref() == Some(&export) && self.progress.is_file() {
            return Ok(());
        }
        let mut file = tempfile::NamedTempFile::new_in(self.progress.parent().unwrap())?;
        serde_json::to_writer(&mut file, &export)?;
        file.persist(&self.progress)?;
        self.exported.replace(Some(export));
        Ok(())
    }

    #[cfg(not(feature = "shelf"))]
    fn transaction(&self, change: impl FnOnce(&AsyncConnection) -> Result<()>) -> Result<()> {
        self.connection.begin_transaction_sync()?;
        let result = change(&self.connection).and_then(|()| {
            self.connection.commit_transaction_sync()?;
            Ok(())
        });
        if result.is_err() {
            let _ = self.connection.rollback_transaction_sync();
        }
        result
    }

    /// Discoveries arrive as a batch. Resolve them against a single snapshot
    /// and publish them together, without touching last-read order.
    pub fn index(&self, metadata: &[Metadata], opened: bool) -> Result<Vec<String>> {
        let records = self.records()?;
        let mut paths = BTreeMap::<&str, Vec<&ShelfItem>>::new();
        let mut digest = BTreeMap::<&str, Vec<&ShelfItem>>::new();
        let mut ids = std::collections::BTreeSet::new();
        for item in &records {
            ids.insert(item.key.as_str());
            paths.entry(&item.path).or_default().push(item);
            digest.entry(&item.digest).or_default().push(item);
        }
        let mut used = std::collections::BTreeSet::new();
        let mut result = Vec::new();
        self.transaction(|tx| {
            for meta in metadata {
                let same_path = paths.get(meta.path.as_str());
                let item = same_path
                    .and_then(|rows| {
                        rows.iter()
                            .copied()
                            .find(|r| r.digest.is_empty() || r.digest == meta.digest)
                    })
                    .or_else(|| {
                        digest.get(meta.digest.as_str())?.iter().copied().find(|r| {
                            meta.path != crate::book::SAMPLE
                                && r.path != crate::book::SAMPLE
                                && !used.contains(&r.key)
                                && std::fs::metadata(&r.path)
                                    .is_err_and(|e| e.kind() == std::io::ErrorKind::NotFound)
                        })
                    });
                let id = if let Some(item) = item {
                    item.key.clone()
                } else if ids.contains(meta.path.as_str()) {
                    let base = format!(
                        "leafline:{}:{}",
                        meta.digest,
                        blake3::hash(meta.path.as_bytes()).to_hex()
                    );
                    let mut key = base.clone();
                    let mut suffix = 0;
                    while ids.contains(key.as_str()) || used.contains(&key) {
                        suffix += 1;
                        key = format!("{base}:{suffix}");
                    }
                    key
                } else {
                    meta.path.clone()
                };
                let hidden = !opened && item.is_some_and(|r| r.hidden);
                let finished = item.is_some_and(|r| r.finished);
                #[cfg(not(feature = "shelf"))]
                {
                    let added = item.map_or_else(now, |r| (r.added as i64).into());
                    if item.is_none() {
                        tx.execute_with_params_sync(
                            "INSERT INTO books(path,title,author,chapter,block,offset,percent,opened) VALUES (?,?,?,?,?,?,0,?)",
                            &[id.as_str().into(),meta.title.as_str().into(),meta.author.as_str().into(),
                              (meta.start.chapter as i64).into(),(meta.start.block as i64).into(),(meta.start.byte as i64).into(),
                              if opened { now() } else { 0_i64.into() }])?;
                    } else if opened {
                        tx.execute_with_params_sync(
                            "UPDATE books SET title=?,author=?,opened=? WHERE path=?",
                            &[
                                meta.title.as_str().into(),
                                meta.author.as_str().into(),
                                now(),
                                id.as_str().into(),
                            ],
                        )?;
                    }
                    if !opened
                        && item.is_some_and(|old| old.title != meta.title || old.author != meta.author)
                    {
                        tx.execute_with_params_sync(
                            "UPDATE books SET title=?,author=? WHERE path=?",
                            &[
                                meta.title.as_str().into(),
                                meta.author.as_str().into(),
                                id.as_str().into(),
                            ],
                        )?;
                    }
                    // A different book at the same location keeps its own history.
                    if let Some(rows) = same_path {
                        for other in rows.iter().filter(|r| r.key != id && !r.hidden) {
                            tx.execute_with_params_sync(
                                "UPDATE locations SET hidden=1 WHERE id=?",
                                &[other.key.as_str().into()],
                            )?;
                        }
                    }
                    tx.execute_with_params_sync(
                        "INSERT OR REPLACE INTO locations(id,file,digest,added,hidden,finished,stamp) VALUES(?,?,?,?,?,?,?)",
                        &[id.as_str().into(),meta.path.as_str().into(),meta.digest.as_str().into(),added,
                          (hidden as i64).into(),(finished as i64).into(),meta.stamp.as_str().into()])?;
                }
                #[cfg(feature = "shelf")]
                {
                    if let Some(rows) = same_path {
                        for other in rows.iter().filter(|r| r.key != id && !r.hidden) {
                            shelf_book(tx, &other.key)?.hidden = true;
                        }
                    }
                    if item.is_none() {
                        ensure!(!tx.books.contains_key(&id), "Duplicate shelf item");
                        tx.books.insert(id.clone(), rsuite_shelf::Book {
                            pos: meta.start.into(),
                            added: timestamp(),
                            ..Default::default()
                        });
                    }
                    let row = shelf_book(tx, &id)?;
                    row.path.clone_from(&meta.path);
                    row.digest.clone_from(&meta.digest);
                    row.stamp.clone_from(&meta.stamp);
                    row.title.clone_from(&meta.title);
                    row.author.clone_from(&meta.author);
                    row.hidden = hidden;
                    row.finished = finished;
                    if opened {
                        row.opened = timestamp();
                    }
                }
                used.insert(id.clone());
                result.push(id);
            }
            Ok(())
        })?;
        Ok(result)
    }
    pub fn enter(&self, path: &str, book: &Book) -> Result<(String, Position)> {
        let id = self
            .index(&[Metadata::new(path, book)], true)?
            .pop()
            .context("Missing book")?;
        #[cfg(not(feature = "shelf"))]
        let pos = {
            let prior = self.connection.query_with_params_sync(
                "SELECT chapter,block,offset FROM books WHERE path=?",
                &[id.as_str().into()],
            )?;
            position(prior.first().context("Missing shelf item")?)?
        };
        #[cfg(feature = "shelf")]
        let pos = self
            .connection
            .read()
            .books
            .get(&id)
            .context("Missing shelf item")?
            .pos
            .into();
        let pos = book.restored(pos);
        self.publish()?;
        Ok((id, pos))
    }
    pub fn change_status(&self, rows: &[ShelfItem], finish: Option<bool>) -> Result<()> {
        self.transaction(|tx| {
            for item in rows {
                let key = item.key.as_str();
                #[cfg(not(feature = "shelf"))]
                {
                    // A discovery may have updated a location since the menu opened.
                    // Backfill legacy rows, then update only the fields being changed.
                    tx.execute_with_params_sync(
                        "INSERT OR IGNORE INTO locations(id,file,digest,added,hidden,finished,stamp) VALUES(?,?,?,?,0,0,?)",
                        &[key.into(), item.path.as_str().into(), item.digest.as_str().into(), (item.added as i64).into(),item.stamp.as_str().into()],
                    )?;
                    if let Some(finished) = finish {
                        tx.execute_with_params_sync(
                            "UPDATE locations SET finished=? WHERE id=?",
                            &[(finished as i64).into(), key.into()],
                        )?;
                        if !finished {
                            tx.execute_with_params_sync(
                                "UPDATE books SET percent=0,chapter=0,block=0,offset=0 WHERE path=?",
                                &[key.into()],
                            )?;
                        }
                    } else {
                        tx.execute_with_params_sync(
                            "UPDATE locations SET hidden=1 WHERE id=?",
                            &[key.into()],
                        )?;
                    }
                }
                #[cfg(feature = "shelf")]
                {
                    let row = shelf_book(tx, key)?;
                    if let Some(finished) = finish {
                        row.finished = finished;
                        if !finished {
                            row.percent = 0;
                            row.pos = Default::default();
                        }
                    } else {
                        row.hidden = true;
                    }
                }
            }
            Ok(())
        })?;
        self.saved.replace(None);
        self.publish()
    }
    #[cfg(not(feature = "shelf"))]
    pub fn roots(&self) -> Result<Vec<PathBuf>> {
        self.connection
            .query_sync("SELECT path FROM folders ORDER BY path")?
            .iter()
            .map(|r| Ok(PathBuf::from(s(r, 0)?)))
            .collect()
    }
    #[cfg(not(feature = "shelf"))]
    pub fn toggle_folder(&self, path: &Path) -> Result<()> {
        let sql = if self.roots()?.iter().any(|p| p == path) {
            "DELETE FROM folders WHERE path=?"
        } else {
            "INSERT OR IGNORE INTO folders(path) VALUES(?)"
        };
        self.connection.execute_with_params_sync(
            sql,
            &[path.to_str().context("Folder path is not UTF-8")?.into()],
        )?;
        Ok(())
    }
    pub fn reading_notes(&self, key: &str, book: &Book) -> Result<Vec<Annotation>> {
        let mut notes = self.notes(key)?;
        for note in &mut notes {
            note.pos = book.restored(note.pos);
        }
        notes.sort_by_key(|note| note.pos);
        Ok(notes)
    }
    pub fn reading_marks(&self, key: &str, book: &Book) -> Result<Vec<Position>> {
        let mut marks: Vec<_> = self
            .marks(key)?
            .into_iter()
            .map(|pos| book.restored(pos))
            .collect();
        marks.sort();
        Ok(marks)
    }
    #[cfg(not(feature = "shelf"))]
    pub fn notes(&self, key: &str) -> Result<Vec<Annotation>> {
        self.connection.query_with_params_sync(
            "SELECT chapter,block,offset,last_byte,note FROM annotations WHERE path=? ORDER BY chapter,block,offset",
            &[key.into()],
        )?.iter().map(|r| {
            Ok(Annotation{pos: position(r)?, end: n(r,3)?, note:s(r,4)?})
        }).collect()
    }
    #[cfg(not(feature = "shelf"))]
    pub fn annotate(&self, key: &str, pos: Position, end: usize, note: Option<&str>) -> Result<()> {
        let mut params = values(key, pos).to_vec();
        if let Some(text) = note {
            params.push((end as i64).into());
            params.push(text.into());
            self.connection.execute_with_params_sync("INSERT OR REPLACE INTO annotations(path,chapter,block,offset,last_byte,note) VALUES (?,?,?,?,?,?)",&params)?;
        } else {
            self.connection.execute_with_params_sync(
                "DELETE FROM annotations WHERE path=? AND chapter=? AND block=? AND offset=?",
                &params,
            )?;
        }
        Ok(())
    }
    pub fn save(&self, key: &str, pos: Position, percent: u8) -> Result<()> {
        #[cfg(not(feature = "shelf"))]
        {
            let [id, c, b, o] = values(key, pos);
            let changed = self.connection.execute_with_params_sync(
                "UPDATE books SET chapter=?,block=?,offset=?,percent=?,opened=? WHERE path=?",
                &[c, b, o, (percent as i64).into(), now(), id],
            )?;
            ensure!(changed == 1, "This book is missing from the shelf");
        }
        #[cfg(feature = "shelf")]
        {
            self.transaction(|tx| {
                let row = shelf_book(tx, key)?;
                row.pos = pos.into();
                row.percent = percent;
                row.opened = timestamp();
                Ok(())
            })?;
        }
        if !self
            .saved
            .borrow()
            .as_ref()
            .is_some_and(|(k, p)| k == key && *p == percent)
        {
            self.publish()?;
            self.saved.replace(Some((key.to_string(), percent)));
        }
        Ok(())
    }
    #[cfg(not(feature = "shelf"))]
    pub fn marks(&self, key: &str) -> Result<Vec<Position>> {
        self.connection
            .query_with_params_sync(
                "SELECT chapter,block,offset FROM marks WHERE path=? ORDER BY chapter,block,offset",
                &[key.into()],
            )?
            .iter()
            .map(position)
            .collect()
    }
    #[cfg(not(feature = "shelf"))]
    pub fn set_mark(&self, key: &str, pos: Position, on: bool) -> Result<()> {
        let sql = if on {
            "INSERT OR IGNORE INTO marks(path,chapter,block,offset) VALUES (?,?,?,?)"
        } else {
            "DELETE FROM marks WHERE path=? AND chapter=? AND block=? AND offset=?"
        };
        self.connection
            .execute_with_params_sync(sql, &values(key, pos))?;
        Ok(())
    }
    /// Read the display settings as one snapshot and one worker request.
    #[cfg(not(feature = "shelf"))]
    pub fn preferences(&self) -> Result<BTreeMap<String, usize>> {
        self.connection
            .query_sync("SELECT name,value FROM preferences")?
            .iter()
            .map(|row| Ok((s(row, 0)?, n(row, 1)?)))
            .collect()
    }

    #[cfg(not(feature = "shelf"))]
    pub fn preference(&self, key: &str, default: usize) -> Result<usize> {
        self.connection
            .query_with_params_sync("SELECT value FROM preferences WHERE name=?", &[key.into()])?
            .first()
            .map(|r| n(r, 0))
            .transpose()
            .map(|v| v.unwrap_or(default))
    }
    #[cfg(not(feature = "shelf"))]
    pub fn set_preference(&self, key: &str, value: usize) -> Result<()> {
        self.connection.execute_with_params_sync(
            "INSERT OR REPLACE INTO preferences(name,value) VALUES (?,?)",
            &[key.into(), (value as i64).into()],
        )?;
        Ok(())
    }
}

// All indexing decisions (identity, relocation, hidden state) and the
// progress exporter above are shared. Only the persistence operations differ.
#[cfg(feature = "shelf")]
mod private_shelf {
    use super::*;
    use rsuite_shelf::{Catalog, Place};

    pub(super) fn timestamp() -> usize {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_micros() as usize
    }

    pub(super) fn shelf_book<'a>(
        tx: &'a mut Catalog,
        key: &str,
    ) -> Result<&'a mut rsuite_shelf::Book> {
        tx.books
            .get_mut(key)
            .context("This book is missing from the shelf")
    }

    impl From<Position> for Place {
        fn from(pos: Position) -> Self {
            Self {
                chapter: pos.chapter,
                block: pos.block,
                byte: pos.byte,
            }
        }
    }

    impl From<Place> for Position {
        fn from(pos: Place) -> Self {
            Self {
                chapter: pos.chapter,
                block: pos.block,
                byte: pos.byte,
                image: None,
            }
        }
    }

    impl Store {
        pub(super) fn transaction(
            &self,
            change: impl FnOnce(&mut Catalog) -> Result<()>,
        ) -> Result<()> {
            self.connection.transaction(change)
        }

        pub fn records(&self) -> Result<Vec<ShelfItem>> {
            let state = self.connection.read();
            let mut rows: Vec<_> = state.books.iter().collect();
            rows.sort_by(|(_, a), (_, b)| {
                b.opened.cmp(&a.opened).then_with(|| a.title.cmp(&b.title))
            });
            Ok(rows
                .into_iter()
                .map(|(key, row)| ShelfItem {
                    key: key.clone(),
                    path: row.path.clone(),
                    title: row.title.clone(),
                    author: row.author.clone(),
                    digest: row.digest.clone(),
                    stamp: row.stamp.clone(),
                    added: row.added,
                    hidden: row.hidden,
                    finished: row.finished,
                    percent: if row.finished {
                        100
                    } else {
                        usize::from(row.percent)
                    },
                })
                .collect())
        }

        pub fn roots(&self) -> Result<Vec<PathBuf>> {
            Ok(self
                .connection
                .read()
                .folders
                .iter()
                .map(PathBuf::from)
                .collect())
        }

        pub fn toggle_folder(&self, path: &Path) -> Result<()> {
            let dir = path.to_str().context("Folder path is not UTF-8")?;
            self.transaction(|tx| {
                if !tx.folders.remove(dir) {
                    tx.folders.insert(dir.to_owned());
                }
                Ok(())
            })
        }

        pub fn notes(&self, key: &str) -> Result<Vec<Annotation>> {
            let state = self.connection.read();
            let Some(book) = state.books.get(key) else {
                return Ok(Vec::new());
            };
            Ok(book
                .notes
                .iter()
                .map(|(&start, (end, text))| Annotation {
                    pos: start.into(),
                    end: *end,
                    note: text.clone(),
                })
                .collect())
        }

        pub fn annotate(
            &self,
            key: &str,
            pos: Position,
            end: usize,
            note: Option<&str>,
        ) -> Result<()> {
            self.transaction(|tx| {
                let notes = &mut shelf_book(tx, key)?.notes;
                if let Some(note) = note {
                    notes.insert(pos.into(), (end, note.to_owned()));
                } else {
                    notes.remove(&pos.into());
                }
                Ok(())
            })
        }

        pub fn marks(&self, key: &str) -> Result<Vec<Position>> {
            let state = self.connection.read();
            let Some(book) = state.books.get(key) else {
                return Ok(Vec::new());
            };
            Ok(book.marks.iter().copied().map(Position::from).collect())
        }

        pub fn set_mark(&self, key: &str, pos: Position, on: bool) -> Result<()> {
            self.transaction(|tx| {
                let marks = &mut shelf_book(tx, key)?.marks;
                if on {
                    marks.insert(pos.into());
                } else {
                    marks.remove(&pos.into());
                }
                Ok(())
            })
        }

        pub fn preferences(&self) -> Result<BTreeMap<String, usize>> {
            Ok(self.connection.read().preferences.clone())
        }

        pub fn preference(&self, key: &str, default: usize) -> Result<usize> {
            Ok(*self
                .connection
                .read()
                .preferences
                .get(key)
                .unwrap_or(&default))
        }

        pub fn set_preference(&self, key: &str, value: usize) -> Result<()> {
            self.transaction(|tx| {
                tx.preferences.insert(key.to_string(), value);
                Ok(())
            })
        }
    }
}

#[cfg(feature = "shelf")]
use private_shelf::{shelf_book, timestamp};

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reopening_retains_independent_progress_and_bookmarks() -> Result<()> {
        let dir = tempfile::tempdir()?;
        let path = dir.path().join("library.db");
        let first = dir.path().join("one.txt");
        let other = dir.path().join("two.txt");
        std::fs::write(&first, "First.\n\nThe second paragraph.")?;
        std::fs::write(&other, "Another book.")?;
        let a = first.to_str().unwrap();
        let b = other.to_str().unwrap();
        let one = Book::open(a)?;
        let two = Book::open(b)?;
        let pos = Position {
            chapter: 0,
            block: 1,
            byte: 4,
            image: None,
        };
        {
            let db = Store::open(&path)?;
            db.enter(a, &one)?;
            db.enter(b, &two)?;
            db.save(a, pos, one.progress(pos))?;
            db.set_mark(a, pos, true)?;
        }
        let db = Store::open(&path)?;
        assert_eq!(db.enter(a, &one)?.1, pos);
        assert_eq!(db.enter(b, &two)?.1, two.start);
        assert_eq!(db.marks(a)?, vec![pos]);
        assert!(db.marks(b)?.is_empty());
        db.annotate(a, pos, 10, Some("My note"))?;
        let moved = dir.path().join("renamed.txt");
        std::fs::rename(&first, &moved)?;
        let moved = moved.to_str().unwrap();
        let (id, restored) = db.enter(moved, &Book::open(moved)?)?;
        assert_eq!(restored, pos);
        assert_eq!(db.marks(&id)?, vec![pos]);
        assert_eq!(db.notes(&id)?[0].note, "My note");
        let progress: serde_json::Value =
            serde_json::from_slice(&std::fs::read(dir.path().join("progress.json"))?)?;
        assert!(progress.get(a).is_none());
        assert_eq!(progress[moved], one.progress(pos));
        std::fs::write(&first, "An unrelated replacement book")?;
        let (new_id, _) = db.enter(a, &Book::open(a)?)?;
        assert!(db.marks(&new_id)?.is_empty());
        assert!(db.notes(&new_id)?.is_empty());
        db.set_mark(a, pos, false)?;
        assert!(db.marks(a)?.is_empty());
        Ok(())
    }
}
