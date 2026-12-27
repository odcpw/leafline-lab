//! Read-only, single-volume EPUB ZIP access. Name lookups use central directory
//! byte keys. Members borrow the seekable input exclusively and never touch disk.
use crc32fast::Hasher;
use flate2::{Decompress, FlushDecompress, Status};
use std::collections::HashMap;
use std::io::{self, BufRead, BufReader, Error, ErrorKind, Read, Seek, SeekFrom, Take};

const END: &[u8; 4] = b"PK\x05\x06";
const MAX_DIRECTORY: u64 = 64 * 1024 * 1024;
const MAX_ENTRIES: u64 = 262_144;
const MARKER: u64 = u32::MAX as u64;

fn invalid(reason: &'static str) -> Error {
    Error::new(ErrorKind::InvalidData, reason)
}

fn add(offset: u64, length: u64) -> io::Result<u64> {
    offset
        .checked_add(length)
        .ok_or_else(|| invalid("ZIP offset overflow"))
}

// Only used on the fixed headers and on fields whose sizes were checked first.
fn word(bytes: &[u8], at: usize) -> u16 {
    u16::from_le_bytes(bytes[at..at + 2].try_into().unwrap())
}
fn dword(bytes: &[u8], at: usize) -> u32 {
    u32::from_le_bytes(bytes[at..at + 4].try_into().unwrap())
}
fn wide(bytes: &[u8], at: usize) -> u64 {
    u64::from_le_bytes(bytes[at..at + 8].try_into().unwrap())
}

fn read_at<const N: usize>(input: &mut (impl Read + Seek), offset: u64) -> io::Result<[u8; N]> {
    let mut header = [0; N];
    input.seek(SeekFrom::Start(offset))?;
    input.read_exact(&mut header)?;
    Ok(header)
}

struct Directory {
    start: u64,
    length: u64,
    count: u64,
    prefix: u64,
}

fn directory(input: &mut (impl Read + Seek)) -> io::Result<Directory> {
    let size = input.seek(SeekFrom::End(0))?;
    // Most EPUBs have no comment. Avoid reading a full 64 KiB on every open.
    let mut length = size.min(512);
    let limit = size.min(22 + u64::from(u16::MAX));
    let (end, entries, bytes, relative) = loop {
        let mut tail = vec![0u8; length as usize];
        input.seek(SeekFrom::Start(size - length))?;
        input.read_exact(&mut tail)?;
        if let Some(i) = tail.windows(22).enumerate().rev().find_map(|(i, w)| {
            (&w[..4] == END && i + 22 + usize::from(word(w, 20)) <= tail.len()).then_some(i)
        }) {
            let record = &tail[i..];
            if word(record, 4) != 0 || word(record, 6) != 0 || word(record, 8) != word(record, 10) {
                return Err(invalid("Multi-volume EPUB archives are unsupported"));
            }
            break (
                size - length + i as u64,
                u64::from(word(record, 10)),
                u64::from(dword(record, 12)),
                u64::from(dword(record, 16)),
            );
        }
        if length == limit {
            return Err(invalid("Missing ZIP end record"));
        }
        length = limit;
    };

    // Use the physical end of the central directory to account for archive
    // prefixes. ZIP64 stores an extra end record immediately before the locator.
    let mut result = (end, entries, bytes, relative);
    if end >= 20 {
        let locator = read_at::<20>(input, end - 20)?;
        if &locator[..4] == b"PK\x06\x07" {
            if end < 76 || dword(&locator, 4) != 0 || dword(&locator, 16) != 1 {
                return Err(invalid("Multi-volume ZIP64 is unsupported"));
            }
            let mut offset = wide(&locator, 8);
            let mut record = read_at::<56>(input, offset)?;
            if &record[..4] != b"PK\x06\x06" {
                offset = end - 76;
                record = read_at::<56>(input, offset)?;
            }
            if &record[..4] != b"PK\x06\x06"
                || wide(&record, 4) < 44
                || add(offset, wide(&record, 4))? != end - 32
                || dword(&record, 16) != 0
                || dword(&record, 20) != 0
                || wide(&record, 24) != wide(&record, 32)
            {
                return Err(invalid("Invalid ZIP64 end record"));
            }
            result = (
                offset,
                wide(&record, 32),
                wide(&record, 40),
                wide(&record, 48),
            );
        }
    }
    let (physical_end, count, length, declared) = result;
    if length > MAX_DIRECTORY || count > MAX_ENTRIES || count > length / 46 {
        return Err(invalid("Invalid or oversized EPUB directory"));
    }
    let start = physical_end
        .checked_sub(length)
        .ok_or_else(|| invalid("Invalid ZIP directory length"))?;
    let prefix = start
        .checked_sub(declared)
        .ok_or_else(|| invalid("Invalid ZIP directory offset"))?;
    Ok(Directory {
        start,
        length,
        count,
        prefix,
    })
}

#[derive(Clone, Copy)]
struct Entry {
    header: u64,
    size: u64,
    packed: u64,
    crc: u32,
    method: u16,
    flags: u16,
}

impl Entry {
    fn parse(input: &mut impl Read, directory: &Directory) -> io::Result<(Box<[u8]>, Self)> {
        let mut fixed = [0; 46];
        input.read_exact(&mut fixed)?;
        if &fixed[..4] != b"PK\x01\x02" || word(&fixed, 34) != 0 {
            return Err(invalid("Invalid EPUB directory entry"));
        }
        let mut entry = Self {
            flags: word(&fixed, 8),
            method: word(&fixed, 10),
            crc: dword(&fixed, 16),
            packed: u64::from(dword(&fixed, 20)),
            size: u64::from(dword(&fixed, 24)),
            header: u64::from(dword(&fixed, 42)),
        };
        let mut name = vec![0; word(&fixed, 28) as usize];
        input.read_exact(&mut name)?;
        let mut extras = vec![0; word(&fixed, 30) as usize];
        input.read_exact(&mut extras)?;
        let comment = u64::from(word(&fixed, 32));
        if io::copy(&mut input.take(comment), &mut io::sink())? != comment {
            return Err(invalid("Truncated ZIP member comment"));
        }
        let mut rest = extras.as_slice();
        while rest.len() >= 4 {
            let kind = word(rest, 0);
            let length = word(rest, 2) as usize;
            let (value, tail) = rest[4..]
                .split_at_checked(length)
                .ok_or_else(|| invalid("Truncated ZIP extra field"))?;
            rest = tail;
            match kind {
                0x0001 => {
                    let mut values = value.chunks_exact(8);
                    for field in [&mut entry.size, &mut entry.packed, &mut entry.header] {
                        if *field == MARKER {
                            *field = wide(
                                values
                                    .next()
                                    .ok_or_else(|| invalid("Truncated ZIP64 field"))?,
                                0,
                            );
                        }
                    }
                }
                0x7075 => {
                    if value.len() < 5
                        || value[0] != 1
                        || dword(value, 1) != crc32fast::hash(&name)
                        || std::str::from_utf8(&value[5..]).is_err()
                    {
                        return Err(invalid("Invalid Unicode path field"));
                    }
                    name = value[5..].to_vec();
                }
                _ => {}
            }
        }
        entry.header = add(directory.prefix, entry.header)?;
        if add(entry.header, 30)? > directory.start {
            return Err(invalid("ZIP member lies outside data area"));
        }
        Ok((name.into_boxed_slice(), entry))
    }
}

/// A bounded index of resource names. Unsupported compression on an unused
/// resource must not prevent opening the book.
pub struct Archive<R> {
    input: BufReader<R>,
    index: HashMap<Box<[u8]>, Entry>,
    data_end: u64,
}

impl<R: Read + Seek> Archive<R> {
    pub fn new(mut reader: R) -> io::Result<Self> {
        let dir = directory(&mut reader)?;
        reader.seek(SeekFrom::Start(dir.start))?;
        let mut input = BufReader::new(reader);
        let mut index = HashMap::new();
        let mut entries = (&mut input).take(dir.length);
        for _ in 0..dir.count {
            let (name, entry) = Entry::parse(&mut entries, &dir)?;
            // The baseline looks up the last central entry for duplicate keys.
            index.insert(name, entry);
        }
        Ok(Self {
            input,
            index,
            data_end: dir.start,
        })
    }

    pub fn by_name(&mut self, name: &str) -> io::Result<Member<'_, R>> {
        let &entry = self.index.get(name.as_bytes()).ok_or(ErrorKind::NotFound)?;
        if entry.flags & 1 != 0 || !matches!(entry.method, 0 | 8) {
            return Err(ErrorKind::Unsupported.into());
        }
        let header = read_at::<30>(&mut self.input, entry.header)?;
        if &header[..4] != b"PK\x03\x04" {
            return Err(invalid("Missing local ZIP header"));
        }
        // Central sizes are authoritative for streaming writers, whose local
        // records may use zeroes, placeholders or a trailing data descriptor.
        let extra = i64::from(word(&header, 26)) + i64::from(word(&header, 28));
        let data = add(entry.header, 30 + extra as u64)?;
        if add(data, entry.packed)? > self.data_end
            || (entry.method == 0 && entry.packed != entry.size)
        {
            return Err(invalid("Invalid ZIP member bounds"));
        }
        self.input.seek_relative(extra)?;
        Ok(Member {
            entry,
            input: (&mut self.input).take(entry.packed),
            inflate: (entry.method == 8).then(|| Decompress::new(false)),
            count: 0,
            checksum: Hasher::new(),
            finished: false,
        })
    }
}

/// A member stream verifies size and CRC on EOF. Short reads of image headers
/// intentionally avoid expanding the rest of the image.
pub struct Member<'a, R> {
    entry: Entry,
    input: Take<&'a mut BufReader<R>>,
    inflate: Option<Decompress>,
    count: u64,
    checksum: Hasher,
    finished: bool,
}

impl<R> Member<'_, R> {
    pub fn size(&self) -> u64 {
        self.entry.size
    }
    pub fn crc32(&self) -> u32 {
        self.entry.crc
    }
}

impl<R: Read> Read for Member<'_, R> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if buf.is_empty() {
            return Ok(0);
        }
        let n = if self.finished {
            0
        } else if let Some(decoder) = &mut self.inflate {
            loop {
                let chunk = self.input.fill_buf()?;
                let before = (decoder.total_in(), decoder.total_out());
                let status = decoder
                    .decompress(chunk, buf, FlushDecompress::None)
                    .map_err(|_| invalid("Invalid DEFLATE data"))?;
                let consumed = (decoder.total_in() - before.0) as usize;
                let written = (decoder.total_out() - before.1) as usize;
                self.input.consume(consumed);
                self.finished = status == Status::StreamEnd;
                if written > 0 || self.finished {
                    break written;
                }
                if consumed == 0 {
                    return Err(invalid("Truncated DEFLATE data"));
                }
            }
        } else {
            self.input.read(buf)?
        };
        self.count = add(self.count, n as u64)?;
        if self.count > self.entry.size {
            return Err(invalid("EPUB resource exceeds declared size"));
        }
        self.checksum.update(&buf[..n]);
        if n == 0
            && (self.count != self.entry.size
                || self.input.limit() != 0
                || self.checksum.clone().finalize() != self.entry.crc)
        {
            return Err(invalid("EPUB resource length or CRC mismatch"));
        }
        Ok(n)
    }
}
