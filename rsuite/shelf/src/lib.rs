//! A private single-writer bookshelf for Linux. Each successful mutation
//! replaces one bounded snapshot. The directory lock survives those renames.
mod codec;

use std::cell::{Ref, RefCell};
use std::collections::{BTreeMap, BTreeSet};
use std::fs::{self, DirBuilder, File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};

#[derive(Clone, Copy, Debug, Default, Eq, Ord, PartialEq, PartialOrd)]
pub struct Place {
    pub chapter: usize,
    pub block: usize,
    pub byte: usize,
}

#[derive(Clone, Debug, Default, Eq, PartialEq)]
pub struct Book {
    pub path: String,
    pub title: String,
    pub author: String,
    pub digest: String,
    pub stamp: String,
    pub added: usize,
    pub opened: usize,
    pub pos: Place,
    pub percent: u8,
    pub hidden: bool,
    pub finished: bool,
    pub marks: BTreeSet<Place>,
    /// End byte and note, indexed by starting position.
    pub notes: BTreeMap<Place, (usize, String)>,
}

#[derive(Clone, Debug, Default, Eq, PartialEq)]
pub struct Catalog {
    /// Stable book identity is independent of the current filesystem path.
    pub books: BTreeMap<String, Book>,
    pub folders: BTreeSet<String>,
    pub preferences: BTreeMap<String, usize>,
}

pub struct Shelf {
    dir: File,
    path: PathBuf,
    state: RefCell<Catalog>,
}

// Linux x86-64 flags. A substituted symlink or FIFO must not be followed or
// block application startup. The caller controls the parent of this directory.
const NOFOLLOW: i32 = 0o400000;
const DIRECTORY: i32 = 0o200000;
const NONBLOCK: i32 = 0o4000;

fn private_error() -> io::Error {
    io::Error::new(
        io::ErrorKind::PermissionDenied,
        "Expected a private bookshelf",
    )
}

fn read_snapshot(path: &Path) -> io::Result<Catalog> {
    let file = match OpenOptions::new()
        .read(true)
        .custom_flags(NOFOLLOW | NONBLOCK)
        .open(path)
    {
        Ok(file) => file,
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(Catalog::default()),
        Err(err) => return Err(err),
    };
    let meta = file.metadata()?;
    if !meta.is_file() || meta.mode() & 0o077 != 0 {
        return Err(private_error());
    }
    if meta.len() > codec::MAX_BYTES as u64 {
        return Err(codec::invalid());
    }
    let mut bytes = Vec::with_capacity(meta.len() as usize);
    file.take(codec::MAX_BYTES as u64 + 1)
        .read_to_end(&mut bytes)?;
    codec::decode(&bytes)
}

impl Shelf {
    pub fn open(directory: &Path) -> io::Result<Self> {
        DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(directory)?;
        let dir = OpenOptions::new()
            .read(true)
            .custom_flags(DIRECTORY | NOFOLLOW)
            .open(directory)?;
        if dir.metadata()?.mode() & 0o022 != 0 {
            return Err(private_error());
        }
        dir.try_lock().map_err(|e| match e {
            std::fs::TryLockError::WouldBlock => io::Error::new(
                io::ErrorKind::WouldBlock,
                "Another reader has this bookshelf open",
            ),
            std::fs::TryLockError::Error(e) => e,
        })?;
        // Keep all operations anchored to the locked directory even if its
        // name changes while the reader is running.
        use std::os::fd::AsRawFd;
        let path = PathBuf::from(format!("/proc/self/fd/{}/library.rsu", dir.as_raw_fd()));
        let state = RefCell::new(read_snapshot(&path)?);
        Ok(Self { dir, path, state })
    }

    pub fn read(&self) -> Ref<'_, Catalog> {
        self.state.borrow()
    }

    pub fn transaction<E: From<io::Error>>(
        &self,
        change: impl FnOnce(&mut Catalog) -> Result<(), E>,
    ) -> Result<(), E> {
        let mut current = self.state.try_borrow_mut().map_err(|_| {
            io::Error::new(io::ErrorKind::WouldBlock, "The bookshelf is already in use")
        })?;
        let mut next = current.clone();
        change(&mut next)?;
        if *current != next {
            let bytes = codec::encode(&next)?;
            self.replace(&bytes)?;
            // Rename already committed the state, even if syncing the
            // directory later reports a durability error.
            *current = next;
            self.dir.sync_all()?;
        }
        Ok(())
    }

    fn replace(&self, bytes: &[u8]) -> io::Result<()> {
        for attempt in 0..32 {
            let tmp = self
                .path
                .with_file_name(format!(".library-{}-{attempt}.tmp", std::process::id()));
            let mut file = match OpenOptions::new()
                .write(true)
                .create_new(true)
                .mode(0o600)
                .open(&tmp)
            {
                Ok(file) => file,
                Err(err) if err.kind() == io::ErrorKind::AlreadyExists => continue,
                Err(err) => return Err(err),
            };
            let result = file.write_all(bytes).and_then(|()| file.sync_all());
            drop(file);
            let result = result.and_then(|()| fs::rename(&tmp, &self.path));
            if result.is_err() {
                let _ = fs::remove_file(tmp);
            }
            return result;
        }
        Err(io::Error::new(
            io::ErrorKind::AlreadyExists,
            "No free bookshelf temporary filename",
        ))
    }
}
