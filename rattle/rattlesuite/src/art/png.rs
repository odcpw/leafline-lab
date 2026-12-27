//! PNG: verify the container and zlib envelope, inflate only the exact
//! expected scanline budget, reconstruct filters, then scatter Adam7 passes.

use super::{Image, MAX_BYTES, valid_size};
use crate::backend;

fn be32(b: &[u8], i: usize) -> u32 {
    u32::from_be_bytes([b[i], b[i + 1], b[i + 2], b[i + 3]])
}

fn crc_table() -> [u32; 256] {
    let mut table = [0u32; 256];
    for i in 0..256 {
        let mut n = i as u32;
        for _ in 0..8 {
            n = if n & 1 == 1 { (n >> 1) ^ 0xedb88320 } else { n >> 1 };
        }
        table[i] = n;
    }
    table
}

fn crc(table: &[u32; 256], data: &[u8]) -> u32 {
    let mut n = 0xffffffffu32;
    for &byte in data {
        n = (n >> 8) ^ table[((n as u8) ^ byte) as usize];
    }
    !n
}

// At most 5552 bytes per reduction keeps the second sum within a u32.
pub(crate) fn adler(seed: u32, data: &[u8]) -> u32 {
    let mut a = seed & 65535;
    let mut b = seed >> 16;
    for part in data.chunks(5552) {
        for &byte in part {
            a += byte as u32;
            b += a;
        }
        a %= 65521;
        b %= 65521;
    }
    (b << 16) | a
}

struct Header {
    w: usize,
    h: usize,
    kind: u8,
    depth: usize,
    channels: usize,
    interlace: bool,
}

fn header(b: &[u8]) -> Option<Header> {
    if b.len() != 13 || b[10] != 0 || b[11] != 0 || b[12] > 1 {
        return None;
    }
    let w = be32(b, 0) as usize;
    let h = be32(b, 4) as usize;
    let kind = b[9];
    let depth = b[8] as usize;
    let channels = match kind {
        0 | 3 => 1,
        2 => 3,
        4 => 2,
        6 => 4,
        _ => return None,
    };
    let legal = depth == 8
        || (depth == 16 && kind != 3)
        || (channels == 1 && (depth == 1 || depth == 2 || depth == 4));
    if !valid_size(w, h) || !legal {
        return None;
    }
    Some(Header {
        w,
        h,
        kind,
        depth,
        channels,
        interlace: b[12] == 1,
    })
}

// Called only after full decode has checked signature, lengths, CRCs,
// decompressed size, filters and checksum. IHDR always occupies 25 bytes.
pub(super) fn simple(bytes: &[u8]) -> bool {
    let mut i = 33;
    while i + 12 < bytes.len() {
        if &bytes[i + 4..i + 8] != b"IDAT" {
            return false;
        }
        i += be32(bytes, i) as usize + 12;
    }
    i + 12 == bytes.len()
}

pub(super) fn decode(bytes: &[u8]) -> Option<Image> {
    // The caller already checked the entire signature.
    let table = crc_table();
    let mut i = 8;
    let mut info: Option<Header> = None;
    let mut palette: &[u8] = &[];
    let mut key: &[u8] = &[];
    let mut z = Vec::new();
    let mut started = false;
    let mut ended = false;
    while bytes.len() - i >= 12 {
        let n = be32(bytes, i) as usize;
        if n > bytes.len() - i - 12 {
            return None;
        }
        let tag = &bytes[i + 4..i + 8];
        let body = &bytes[i + 8..i + 8 + n];
        for &c in tag {
            if !c.is_ascii_alphabetic() {
                return None;
            }
        }
        if crc(&table, &bytes[i + 4..i + 8 + n]) != be32(bytes, i + 8 + n) {
            return None;
        }
        i += n + 12;
        if info.is_none() {
            if tag != b"IHDR" {
                return None;
            }
            info = Some(header(body)?);
            continue;
        }
        let head = info.as_ref()?;
        if tag == b"IDAT" {
            if ended || (head.kind == 3 && palette.is_empty()) {
                return None;
            }
            if !started {
                // All IDAT data must fit in the remaining container. Avoid
                // geometric growth beyond the input limit on many chunks.
                z = Vec::with_capacity(n + bytes.len() - i);
                started = true;
            }
            z.extend_from_slice(body);
            continue;
        }
        ended = started;
        if tag == b"IEND" {
            if n != 0 || i != bytes.len() || !started {
                return None;
            }
            return reconstruct(head, palette, key, z);
        } else if tag == b"PLTE" {
            if started
                || !palette.is_empty()
                || !key.is_empty()
                || n == 0
                || n % 3 != 0
                || n > 768
                || head.kind == 0
                || head.kind == 4
                || (head.kind == 3 && n > (3 << head.depth))
            {
                return None;
            }
            palette = body;
        } else if tag == b"tRNS" {
            let valid = match head.kind {
                0 => n == 2,
                2 => n == 6,
                3 => n > 0 && n <= palette.len() / 3,
                _ => false,
            };
            if started || !key.is_empty() || !valid {
                return None;
            }
            if head.kind != 3 {
                for pair in body.chunks(2) {
                    if (pair[0] as usize * 256 + pair[1] as usize) >= (1usize << head.depth) {
                        return None;
                    }
                }
            }
            key = body;
        } else if tag[0] & 32 == 0 {
            return None; // unknown critical chunk, including duplicate IHDR
        }
    }
    None
}

fn paeth(a: u8, b: u8, c: u8) -> u8 {
    let da = (b as i32 - c as i32).abs();
    let db = (a as i32 - c as i32).abs();
    let dc = (a as i32 + b as i32 - 2 * c as i32).abs();
    if da <= db && da <= dc {
        a
    } else if db <= dc {
        b
    } else {
        c
    }
}

fn unfilter(data: &mut [u8], at: usize, size: usize, step: usize, first: bool) -> Option<()> {
    let method = data[at];
    if method == 0 {
        return Some(());
    }
    for i in 0..size {
        let p = at + i + 1;
        let a = if i >= step { data[p - step] } else { 0 };
        let b = if first { 0 } else { data[p - size - 1] };
        let c = if !first && i >= step {
            data[p - size - 1 - step]
        } else {
            0
        };
        let pred = match method {
            1 => a,
            2 => b,
            3 => ((a as u16 + b as u16) >> 1) as u8,
            4 => paeth(a, b, c),
            _ => return None,
        };
        data[p] = data[p].wrapping_add(pred);
    }
    Some(())
}

fn pixel(head: &Header, line: &[u8], x: usize, palette: &[u8], key: &[u8]) -> Option<[u8; 4]> {
    let depth = head.depth;
    let max = (1u32 << depth) - 1;
    let mut samples = [0u32; 4];
    if depth < 8 {
        let bit = x * depth;
        samples[0] = (line[bit / 8] as u32 >> (8 - depth - bit % 8)) & max;
    } else {
        for k in 0..head.channels {
            let i = (x * head.channels + k) * (depth / 8);
            samples[k] = if depth == 8 {
                line[i] as u32
            } else {
                (line[i] as u32) * 256 + line[i + 1] as u32
            };
        }
    }
    if head.kind == 3 {
        let idx = samples[0] as usize;
        if idx >= palette.len() / 3 {
            return None;
        }
        let alpha = if idx < key.len() { key[idx] } else { 255 };
        return Some([
            palette[3 * idx],
            palette[3 * idx + 1],
            palette[3 * idx + 2],
            alpha,
        ]);
    }
    let mut transparent = !key.is_empty();
    let mut v = [255u8; 4];
    for k in 0..head.channels {
        if transparent && samples[k] != (key[2 * k] as u32 * 256 + key[2 * k + 1] as u32) {
            transparent = false;
        }
        v[k] = ((samples[k] * 255 + max / 2) / max) as u8;
    }
    if head.kind == 0 || head.kind == 4 {
        v[3] = v[1];
        v[1] = v[0];
        v[2] = v[0];
    }
    if transparent {
        v[3] = 0;
    }
    Some(v)
}

fn reconstruct(head: &Header, palette: &[u8], key: &[u8], z: Vec<u8>) -> Option<Image> {
    // Passes in wire order; the eighth describes the non-interlaced case.
    let patterns = [
        (0usize, 0usize, 8usize, 8usize),
        (4, 0, 8, 8),
        (0, 4, 4, 8),
        (2, 0, 4, 4),
        (0, 2, 2, 4),
        (1, 0, 2, 2),
        (0, 1, 1, 2),
        (0, 0, 1, 1),
    ];
    let passes = if head.interlace {
        &patterns[..7]
    } else {
        &patterns[7..]
    };
    let bits = head.depth * head.channels;
    let mut size = 0;
    for &(x, y, dx, dy) in passes {
        if x < head.w && y < head.h {
            let cols = (head.w - x + dx - 1) / dx;
            let rows = (head.h - y + dy - 1) / dy;
            size += rows * (1 + (bits * cols + 7) / 8);
        }
    }
    // Consume the compressed buffer before allocating the RGBA image.
    let mut data = backend::unpack(z, size, MAX_BYTES)?;
    let mut pixels = vec![0u8; 4 * head.w * head.h];
    let mut pos = 0;
    for &(x, y, dx, dy) in passes {
        if x >= head.w || y >= head.h {
            continue;
        }
        let cols = (head.w - x + dx - 1) / dx;
        let size = (bits * cols + 7) / 8;
        let mut row = y;
        while row < head.h {
            unfilter(&mut data, pos, size, (bits + 7) / 8, row == y)?;
            let line = &data[pos + 1..pos + 1 + size];
            // For truecolor rows without a transparency key, an 8-bit
            // sample is already the final channel value. Skip the generic
            // bit unpacking, scaling and scattered Adam7 writes.
            if dx == 1 && head.depth == 8 && key.is_empty()
                && (head.kind == 2 || head.kind == 6)
            {
                let start = 4 * (row * head.w + x);
                let dest = &mut pixels[start..start + cols * 4];
                if head.kind == 6 {
                    dest.copy_from_slice(line);
                } else {
                    for (i, rgb) in line.chunks(3).enumerate() {
                        dest[4 * i..4 * i + 4].copy_from_slice(&[rgb[0], rgb[1], rgb[2], 255]);
                    }
                }
            } else {
                for col in 0..cols {
                    let i = 4 * (row * head.w + x + col * dx);
                    let color = pixel(head, line, col, palette, key)?;
                    pixels[i..i + 4].copy_from_slice(&color);
                }
            }
            pos += size + 1;
            row += dy;
        }
    }
    Some(Image {
        w: head.w,
        h: head.h,
        pixels,
    })
}

fn finish_chunk(out: &mut Vec<u8>, start: usize, table: &[u32; 256]) {
    let length = (out.len() - start - 8) as u32;
    out[start..start + 4].copy_from_slice(&length.to_be_bytes());
    let sum = crc(table, &out[start + 4..]);
    out.extend_from_slice(&sum.to_be_bytes());
}

/// Write RGBA8 with stored DEFLATE blocks directly into the IDAT chunk.
/// Group whole rows in each block; 8192*4+1 always fits in a block.
pub(super) fn encode(image: &Image) -> Vec<u8> {
    let table = crc_table();
    let stride = image.w * 4 + 1;
    let block_rows = 65535 / stride;
    let mut out = Vec::with_capacity(stride * image.h + 63 + 5 * (image.h / block_rows + 1));
    out.extend_from_slice(b"\x89PNG\r\n\x1a\n\0\0\0\0IHDR");
    out.extend_from_slice(&(image.w as u32).to_be_bytes());
    out.extend_from_slice(&(image.h as u32).to_be_bytes());
    out.extend_from_slice(&[8, 6, 0, 0, 0]);
    finish_chunk(&mut out, 8, &table);
    let start = out.len();
    out.extend_from_slice(b"\0\0\0\0IDAT\x78\x01");
    let mut sum = 1;
    let mut y = 0;
    while y < image.h {
        let bottom = (y + block_rows).min(image.h);
        let n = ((bottom - y) * stride) as u16;
        out.push(if bottom == image.h { 1 } else { 0 });
        out.extend_from_slice(&n.to_le_bytes());
        out.extend_from_slice(&(!n).to_le_bytes());
        let raw = out.len();
        for row in y..bottom {
            out.push(0);
            let start = row * image.w * 4;
            out.extend_from_slice(&image.pixels[start..start + image.w * 4]);
        }
        sum = adler(sum, &out[raw..]);
        y = bottom;
    }
    out.extend_from_slice(&sum.to_be_bytes());
    finish_chunk(&mut out, start, &table);
    out.extend_from_slice(b"\0\0\0\0IEND\xaeB`\x82");
    out
}
