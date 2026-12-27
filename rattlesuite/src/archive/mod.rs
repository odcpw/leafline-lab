//! In-memory ZIP reader for EPUB. Validate the entire index and the layout of
//! the local records first; decompress and check individual files on demand.
//! Only single-disk, contiguous classic ZIP records with stored or raw DEFLATE
//! payloads are supported. Nothing here maps a path to the host filesystem.

const MAX_ARCHIVE: usize = 128 * 1024 * 1024;
const MAX_DIRECTORY: usize = 16 * 1024 * 1024;
const MAX_ENTRIES: usize = 16_384;
const MAX_NAME: usize = 4096;
const MAX_PACKED: usize = 16 * 1024 * 1024;
const MAX_FILE: usize = 8 * 1024 * 1024;
const MAX_TOTAL: usize = 64 * 1024 * 1024;

pub struct Archive {
    bytes: Vec<u8>,
    files: Vec<Member>,
    table: [u32; 256],
}

struct Member {
    name: String,
    start: usize,
    packed: usize,
    size: usize,
    crc: u32,
    deflated: bool,
}

// Callers first check the length of the containing record.
fn word(b: &[u8], n: usize) -> u16 {
    u16::from_le_bytes([b[n], b[n + 1]])
}

fn dword(b: &[u8], n: usize) -> u32 {
    u32::from_le_bytes([b[n], b[n + 1], b[n + 2], b[n + 3]])
}

fn crc_table() -> [u32; 256] {
    let mut table = [0u32; 256];
    for i in 0usize..256 {
        let mut v = i as u32;
        for _ in 0..8 {
            v = if v & 1 == 0 { v >> 1 } else { (v >> 1) ^ 0xedb88320 };
        }
        table[i] = v;
    }
    table
}

fn crc32(table: &[u32], data: &[u8]) -> u32 {
    let mut crc = 0xffffffffu32;
    for &byte in data {
        let i = ((crc ^ byte as u32) & 255) as usize;
        crc = table[i] ^ (crc >> 8);
    }
    !crc
}

// The comment can contain signature bytes; its declared end must be EOF.
fn directory(bytes: &[u8]) -> Result<(usize, usize, usize), String> {
    if bytes.len() < 22 || bytes.len() > MAX_ARCHIVE {
        return Err("Invalid ZIP archive size".to_string());
    }
    let last = bytes.len() - 22;
    let mut end: Option<usize> = None;
    for n in 0..=last.min(65535) {
        let p = last - n;
        if bytes[p] == b'P' && dword(bytes, p) == 0x06054b50 && word(bytes, p + 20) as usize == n {
            if end.is_some() {
                return Err("Ambiguous ZIP end record".to_string());
            }
            end = Some(p);
        }
    }
    let Some(p) = end else {
        return Err("Missing ZIP end record".to_string());
    };
    let count = word(bytes, p + 10) as usize;
    if dword(bytes, p + 4) != 0 || word(bytes, p + 8) as usize != count {
        return Err("Multi-disk ZIP is not supported".to_string());
    }
    let size = dword(bytes, p + 12) as usize;
    let start = dword(bytes, p + 16) as usize;
    if count == 0 || count > MAX_ENTRIES || size > MAX_DIRECTORY {
        return Err("Empty or oversized ZIP directory".to_string());
    }
    if start > p || size != p - start || size < count * 46 {
        return Err("Invalid ZIP directory bounds".to_string());
    }
    Ok((start, p, count))
}

// Pair local offsets with offsets in the central directory. Use physical order,
// not central order, to give each local record a disjoint, exact byte range.
fn locations(dir: &[u8], count: usize) -> Result<Vec<(usize, usize)>, String> {
    let mut records = Vec::with_capacity(count);
    let mut p = 0usize;
    for _ in 0..count {
        let h = &dir[p..];
        if h.len() < 46 || dword(h, 0) != 0x02014b50 || word(h, 34) != 0 {
            return Err("Invalid ZIP central header".to_string());
        }
        let len = 46 + word(h, 28) as usize + word(h, 30) as usize + word(h, 32) as usize;
        if len > h.len() {
            return Err("Truncated ZIP central header".to_string());
        }
        records.push((dword(h, 42) as usize, p));
        p += len;
    }
    if p != dir.len() {
        return Err("Unaccounted data in ZIP directory".to_string());
    }
    records.sort_unstable();
    if records[0].0 != 0 {
        return Err("Missing first ZIP local record".to_string());
    }
    Ok(records)
}

// OCF uses UTF-8 names even when the ZIP producer did not set bit 11. Never
// interpret a ZIP name as a URI: percent decoding belongs to href resolution.
fn member_name(bytes: &[u8], host: u8, attrs: u32) -> Result<&str, String> {
    let Ok(name) = std::str::from_utf8(bytes) else {
        return Err("Non-UTF-8 ZIP member name".to_string());
    };
    for c in name.chars() {
        if c.is_control() || c == '\\' || c == ':' {
            return Err("Unsafe character in ZIP member name".to_string());
        }
    }
    let path = name.strip_suffix('/').unwrap_or(name);
    for part in path.split('/') {
        if part.is_empty() || part == "." || part == ".." {
            return Err("Non-canonical ZIP member path".to_string());
        }
    }
    let folder = name.ends_with('/');
    if attrs & 8 != 0 || (attrs & 16 != 0 && !folder) {
        return Err("Invalid ZIP directory attributes".to_string());
    }
    if host == 3 || host == 19 {
        let kind = (attrs >> 16) & 0xf000;
        let expected = if folder { 0x4000u32 } else { 0x8000u32 };
        if kind != 0 && kind != expected {
            return Err("ZIP links and special files are not supported".to_string());
        }
    }
    Ok(name)
}

// Ignore bounded metadata (timestamps, UID/GID, etc.), not fields that change
// how the member is identified, sized or decrypted.
fn extras(data: &[u8], name: &[u8], table: &[u32]) -> Result<(), String> {
    let mut p = 0usize;
    let mut unicode = false;
    while p < data.len() {
        if data.len() - p < 4 {
            return Err("Truncated ZIP extra field".to_string());
        }
        let tag = word(data, p);
        let size = word(data, p + 2) as usize;
        p += 4;
        if size > data.len() - p {
            return Err("Invalid ZIP extra field size".to_string());
        }
        if tag == 1 || tag == 0x9901 || (tag >= 0x0014 && tag <= 0x0019) {
            return Err("ZIP64 and encrypted ZIP extensions are not supported".to_string());
        }
        if tag == 0x7075 {
            let field = &data[p..p + size];
            if unicode || size < 5 || field[0] != 1 || dword(field, 1) != crc32(table, name)
                || &field[5..] != name
            {
                return Err("Ambiguous Unicode ZIP member name".to_string());
            }
            unicode = true;
        }
        p += size;
    }
    Ok(())
}

// When bit 3 is set, a writer may leave placeholders in the local header.
// The descriptor is mandatory; its signature is optional. Use its exact
// extent, so an unsigned descriptor with CRC 0x08074b50 works too.
fn check_sizes(local: &[u8], tail: &[u8], central: &[u8], streaming: bool) -> bool {
    let values = &central[16..28];
    if !streaming {
        return &local[14..26] == values && tail.is_empty();
    }
    for i in 0usize..3 {
        let field = dword(local, 14 + 4 * i);
        if field != 0 && field != dword(values, 4 * i) {
            return false;
        }
    }
    tail == values || (tail.len() == 16 && dword(tail, 0) == 0x08074b50 && &tail[4..] == values)
}

fn member(h: &[u8], local: &[u8], at: usize, table: &[u32]) -> Result<Member, String> {
    let flags = word(h, 8);
    let method = word(h, 10);
    if word(h, 6) > 20 || (method != 0 && method != 8) {
        return Err("Unsupported ZIP version or compression method".to_string());
    }
    if flags & !0x080eu16 != 0 || (method == 0 && flags & 6 != 0) {
        return Err("Encrypted ZIP or unsupported ZIP flags".to_string());
    }
    let crc = dword(h, 16);
    let packed = dword(h, 20) as usize;
    let size = dword(h, 24) as usize;
    let n = word(h, 28) as usize;
    if n == 0 || n > MAX_NAME || size > MAX_FILE || packed > MAX_PACKED {
        return Err("ZIP member exceeds reading limits".to_string());
    }
    let raw = &h[46..46 + n];
    let name = member_name(raw, h[5], dword(h, 38))?;
    if (method == 0 && packed != size) || (method == 8 && packed < 2)
        || (name.ends_with('/') && size != 0) || (size == 0 && crc != 0)
    {
        return Err("Invalid ZIP member sizes".to_string());
    }
    extras(&h[46 + n..46 + n + word(h, 30) as usize], raw, table)?;

    // The shared header fields cover version, flags, method, time and date.
    if local.len() < 30 || dword(local, 0) != 0x04034b50 || &local[4..14] != &h[6..16]
        || word(local, 26) as usize != n
    {
        return Err("Inconsistent ZIP local header".to_string());
    }
    let start = 30 + n + word(local, 28) as usize;
    if start > local.len() || packed > local.len() - start || &local[30..30 + n] != raw {
        return Err("Invalid ZIP local name or overlapping records".to_string());
    }
    extras(&local[30 + n..start], raw, table)?;
    if !check_sizes(local, &local[start + packed..], h, flags & 8 != 0) {
        return Err("Inconsistent ZIP sizes, CRC or data descriptor".to_string());
    }
    Ok(Member {
        name: name.to_string(),
        start: at + start,
        packed,
        size,
        crc,
        deflated: method == 8,
    })
}

fn check_names(files: &[Member]) -> Result<(), String> {
    for i in 1..files.len() {
        let name = files[i - 1].name.as_str();
        let next = files[i].name.as_str();
        if name == next {
            return Err("Duplicate ZIP member name".to_string());
        }
        if !name.ends_with('/') && next.starts_with(name) {
            // A file cannot be a directory, even implicitly. For example,
            // "a-1" can sort between "a" and "a/b", so check the lower bound.
            let mut prefix = name.to_string();
            prefix.push('/');
            let at = match files.binary_search_by(|f| f.name.cmp(&prefix)) {
                Ok(i) => i,
                Err(i) => i,
            };
            if at < files.len() && files[at].name.starts_with(prefix.as_str()) {
                return Err("Conflicting ZIP file and directory names".to_string());
            }
        }
    }
    Ok(())
}

impl Archive {
    /// The total expansion limit counts each member once. A caller loading
    /// the same file repeatedly must also bound its own cumulative work.
    pub fn parse(bytes: Vec<u8>) -> Result<Archive, String> {
        let (start, end, count) = directory(&bytes)?;
        let dir = &bytes[start..end];
        let records = locations(dir, count)?;
        let table = crc_table();
        let mut files = Vec::with_capacity(count);
        let mut total = 0usize;
        for i in 0..count {
            let (at, offset) = records[i];
            let next = if i + 1 == count { start } else { records[i + 1].0 };
            if at >= next || next > start {
                return Err("Invalid or shared ZIP local offset".to_string());
            }
            let file = member(&dir[offset..], &bytes[at..next], at, &table)?;
            total += file.size;
            if total > MAX_TOTAL {
                return Err("ZIP expanded size exceeds reading limit".to_string());
            }
            files.push(file);
        }
        files.sort_unstable_by(|a, b| a.name.cmp(&b.name));
        check_names(&files)?;
        Ok(Archive { bytes, files, table })
    }

    fn lookup(&self, path: &str) -> Option<&Member> {
        if path.ends_with('/') {
            return None;
        }
        let i = self.files.binary_search_by(|f| f.name.as_str().cmp(path)).ok()?;
        Some(&self.files[i])
    }

    /// Exact, case-sensitive file lookup; directories are not resources.
    pub fn contains(&self, path: &str) -> bool {
        self.lookup(path).is_some()
    }

    /// Return data only after checking its declared lengths and CRC-32.
    pub fn read(&self, path: &str) -> Result<Vec<u8>, String> {
        let Some(file) = self.lookup(path) else {
            return Err("ZIP member not found".to_string());
        };
        let input = &self.bytes[file.start..file.start + file.packed];
        let bytes = if file.deflated {
            let mut out = vec![0u8; file.size];
            let Ok((written, consumed)) = inflate::inflate(input, &mut out) else {
                return Err("Invalid ZIP deflate stream".to_string());
            };
            if written != file.size || consumed != input.len() {
                return Err("ZIP deflate length mismatch".to_string());
            }
            out
        } else {
            input.to_vec()
        };
        if crc32(&self.table, &bytes) != file.crc {
            return Err("ZIP member CRC mismatch".to_string());
        }
        Ok(bytes)
    }
}
