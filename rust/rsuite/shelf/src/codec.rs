//! Version 1. Little-endian unsigned integers, UTF-8 strings prefixed by
//! byte length, sorted maps and sets. The trailing checksum detects accidental
//! damage. Unknown versions, duplicate keys and trailing data are errors.
use super::{Book, Catalog, Place};
use std::io::{self, Read, Result};

const MAGIC: &[u8] = b"RSHELF\0\x01";
pub const MAX_BYTES: usize = 32 * 1024 * 1024;
const MAX_BOOKS: usize = 65_536;
const MAX_ITEMS: usize = 262_144;
const MAX_FOLDERS: usize = 4096;
const MAX_PREFS: usize = 1024;
const MAX_TEXT: usize = 1024 * 1024;

pub fn invalid() -> io::Error {
    io::Error::new(
        io::ErrorKind::InvalidData,
        "Damaged, unsupported or oversized library.rsu",
    )
}

fn require(ok: bool) -> Result<()> {
    if ok { Ok(()) } else { Err(invalid()) }
}

fn checksum(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf29ce484222325, |hash, &byte| {
        (hash ^ u64::from(byte)).wrapping_mul(0x100000001b3)
    })
}

struct Writer(Vec<u8>);

impl Writer {
    fn word(&mut self, n: usize) {
        self.0.extend_from_slice(&(n as u64).to_le_bytes());
    }

    fn count(&mut self, n: usize, max: usize) -> Result<()> {
        require(n <= max && self.0.len() <= MAX_BYTES)?;
        self.0.extend_from_slice(&(n as u32).to_le_bytes());
        Ok(())
    }

    fn text(&mut self, text: &str) -> Result<()> {
        self.count(text.len(), MAX_TEXT)?;
        require(self.0.len() + text.len() <= MAX_BYTES)?;
        self.0.extend_from_slice(text.as_bytes());
        Ok(())
    }

    fn place(&mut self, pos: Place) {
        self.word(pos.chapter);
        self.word(pos.block);
        self.word(pos.byte);
    }
}

pub fn encode(data: &Catalog) -> Result<Vec<u8>> {
    let mut w = Writer(MAGIC.to_vec());
    w.count(data.books.len(), MAX_BOOKS)?;
    let mut remaining = MAX_ITEMS;
    for (id, book) in &data.books {
        require(!id.is_empty() && !book.path.is_empty() && book.percent <= 100)?;
        for field in [
            id,
            &book.path,
            &book.title,
            &book.author,
            &book.digest,
            &book.stamp,
        ] {
            w.text(field)?;
        }
        w.word(book.added);
        w.word(book.opened);
        w.place(book.pos);
        w.0.push(book.percent);
        w.0.push(u8::from(book.hidden) | u8::from(book.finished) << 1);
        w.count(book.marks.len(), remaining)?;
        remaining -= book.marks.len();
        for &place in &book.marks {
            w.place(place);
        }
        w.count(book.notes.len(), remaining)?;
        remaining -= book.notes.len();
        for (&place, (end, text)) in &book.notes {
            w.place(place);
            w.word(*end);
            w.text(text)?;
        }
    }
    w.count(data.folders.len(), MAX_FOLDERS)?;
    for folder in &data.folders {
        w.text(folder)?;
    }
    w.count(data.preferences.len(), MAX_PREFS)?;
    for (name, &value) in &data.preferences {
        w.text(name)?;
        w.word(value);
    }
    require(w.0.len() + 8 <= MAX_BYTES)?;
    w.0.extend_from_slice(&checksum(&w.0).to_le_bytes());
    Ok(w.0)
}

struct Reader<'a>(&'a [u8]);

impl Reader<'_> {
    fn take<const N: usize>(&mut self) -> Result<[u8; N]> {
        let mut out = [0; N];
        self.0.read_exact(&mut out)?;
        Ok(out)
    }

    fn word(&mut self) -> Result<usize> {
        usize::try_from(u64::from_le_bytes(self.take()?)).map_err(|_| invalid())
    }

    fn count(&mut self, maximum: usize) -> Result<usize> {
        let count = u32::from_le_bytes(self.take()?) as usize;
        require(count <= maximum)?;
        Ok(count)
    }

    fn text(&mut self) -> Result<String> {
        let len = self.count(MAX_TEXT)?;
        let (bytes, rest) = self.0.split_at_checked(len).ok_or_else(invalid)?;
        self.0 = rest;
        Ok(std::str::from_utf8(bytes)
            .map_err(|_| invalid())?
            .to_owned())
    }

    fn place(&mut self) -> Result<Place> {
        Ok(Place {
            chapter: self.word()?,
            block: self.word()?,
            byte: self.word()?,
        })
    }
}

pub fn decode(bytes: &[u8]) -> Result<Catalog> {
    require(bytes.len() <= MAX_BYTES && bytes.len() >= MAGIC.len() + 8)?;
    let (payload, tail) = bytes.split_at(bytes.len() - 8);
    require(checksum(payload).to_le_bytes() == tail)?;
    let mut r = Reader(payload.strip_prefix(MAGIC).ok_or_else(invalid)?);
    let mut data = Catalog::default();
    let mut remaining = MAX_ITEMS;
    for _ in 0..r.count(MAX_BOOKS)? {
        let id = r.text()?;
        let mut book = Book {
            path: r.text()?,
            title: r.text()?,
            author: r.text()?,
            digest: r.text()?,
            stamp: r.text()?,
            added: r.word()?,
            opened: r.word()?,
            pos: r.place()?,
            ..Book::default()
        };
        let [percent, flags] = r.take()?;
        require(!id.is_empty() && !book.path.is_empty() && percent <= 100 && flags <= 3)?;
        book.percent = percent;
        book.hidden = flags & 1 != 0;
        book.finished = flags & 2 != 0;
        let marks = r.count(remaining)?;
        remaining -= marks;
        for _ in 0..marks {
            require(book.marks.insert(r.place()?))?;
        }
        let notes = r.count(remaining)?;
        remaining -= notes;
        for _ in 0..notes {
            require(
                book.notes
                    .insert(r.place()?, (r.word()?, r.text()?))
                    .is_none(),
            )?;
        }
        require(data.books.insert(id, book).is_none())?;
    }
    for _ in 0..r.count(MAX_FOLDERS)? {
        require(data.folders.insert(r.text()?))?;
    }
    for _ in 0..r.count(MAX_PREFS)? {
        require(data.preferences.insert(r.text()?, r.word()?).is_none())?;
    }
    require(r.0.is_empty())?;
    Ok(data)
}
