//! GIF87a / GIF89a first frame. Read the LZW stream through its sub-blocks
//! rather than copying it, and paint directly into the logical screen.

use super::{Image, valid_size};

fn word(b: &[u8], at: usize) -> usize {
    b[at] as usize + 256 * b[at + 1] as usize
}

fn table<'a>(bytes: &'a [u8], pos: &mut usize, flags: u8) -> Option<&'a [u8]> {
    let length = if flags & 128 == 0 {
        0
    } else {
        6usize << (flags & 7)
    };
    let data = bytes.get(*pos..*pos + length)?;
    *pos += length;
    Some(data)
}

struct Bits<'a> {
    data: &'a [u8],
    pos: usize,
    left: usize,
    bits: u32,
    count: usize,
}

impl<'a> Bits<'a> {
    fn code(&mut self, width: usize) -> Option<usize> {
        while self.count < width {
            if self.left == 0 {
                self.left = *self.data.get(self.pos)? as usize;
                self.pos += 1;
                if self.left == 0 || self.left > self.data.len() - self.pos {
                    return None;
                }
            }
            self.bits |= (self.data[self.pos] as u32) << self.count;
            self.pos += 1;
            self.left -= 1;
            self.count += 8;
        }
        let code = self.bits as usize & ((1usize << width) - 1);
        self.count -= width;
        self.bits >>= width;
        Some(code)
    }
}

struct Frame<'a> {
    palette: &'a [u8],
    transparent: Option<u8>,
    width: usize,
    // Offset of each scanline's first pixel in screen space, in wire order.
    starts: Vec<usize>,
}

fn lzw(bits: &mut Bits<'_>, min: usize, frame: &Frame<'_>, pixels: &mut [u8]) -> Option<()> {
    let clear = 1usize << min;
    let end = clear + 1;
    let mut width = min + 1;
    let mut next = end + 1;
    let mut prefix = [0u16; 4096];
    let mut suffix = [0u8; 4096];
    let mut stack = [0u8; 4096];
    let mut previous = end;
    let mut first = 0u8;
    let mut written = 0usize;
    let total = frame.width * frame.starts.len();
    // Every non-control code produces at least one pixel. Bound clear spam.
    for _ in 0..2 * total + 4096 {
        let code = bits.code(width)?;
        if code == clear {
            width = min + 1;
            next = end + 1;
            previous = end;
            continue;
        }
        if code == end {
            if written != total || bits.left != 0 || *bits.data.get(bits.pos)? != 0 {
                return None;
            }
            let tag = *bits.data.get(bits.pos + 1)?;
            if tag != 0x3b && tag != 0x21 && tag != 0x2c {
                return None;
            }
            return Some(());
        }
        if code > next || (previous == end && code >= clear) {
            return None;
        }
        let mut cursor = code;
        let mut n = 0usize;
        // The one legal forward reference spells previous + its first byte.
        if code == next {
            stack[n] = first;
            n += 1;
            cursor = previous;
        }
        while cursor >= clear {
            if cursor <= end || cursor >= next || n >= 4095 {
                return None;
            }
            stack[n] = suffix[cursor];
            n += 1;
            cursor = prefix[cursor] as usize;
        }
        first = cursor as u8;
        stack[n] = first;
        n += 1;
        if previous != end && next < 4096 {
            prefix[next] = previous as u16;
            suffix[next] = first;
            next += 1;
            if width < 12 && next == 1usize << width {
                width += 1;
            }
        }
        previous = code;
        if n > total - written {
            return None;
        }
        while n != 0 {
            n -= 1;
            let index = stack[n];
            let p = 3 * index as usize;
            let color = frame.palette.get(p..p + 3)?;
            let i = 4 * (frame.starts[written / frame.width] + written % frame.width);
            pixels[i..i + 3].copy_from_slice(color);
            pixels[i + 3] = if frame.transparent == Some(index) { 0 } else { 255 };
            written += 1;
        }
    }
    None
}

pub(super) fn decode(bytes: &[u8]) -> Option<Image> {
    if bytes.len() < 14 || *bytes.last()? != 0x3b {
        return None;
    }
    let w = word(bytes, 6);
    let h = word(bytes, 8);
    if !valid_size(w, h) {
        return None;
    }
    let mut pos = 13;
    let global = table(bytes, &mut pos, bytes[10])?;
    let mut transparent = None;
    while *bytes.get(pos)? == 0x21 {
        let label = *bytes.get(pos + 1)?;
        pos += 2;
        if label == 0xf9 {
            let control = bytes.get(pos..pos + 6)?;
            if control[0] != 4 || control[5] != 0 {
                return None;
            }
            transparent = if control[1] & 1 != 0 {
                Some(control[4])
            } else {
                None
            };
            pos += 6;
        } else if label == 0xff || label == 0xfe {
            // Application and comment extension payloads are not interpreted.
            loop {
                let len = *bytes.get(pos)? as usize;
                pos += len + 1;
                if len == 0 {
                    break;
                }
            }
        } else {
            return None;
        }
    }
    let descriptor = bytes.get(pos..pos + 10)?;
    pos += 10;
    let left = word(descriptor, 1);
    let top = word(descriptor, 3);
    let width = word(descriptor, 5);
    let height = word(descriptor, 7);
    if descriptor[0] != 0x2c || width == 0 || height == 0 || left + width > w || top + height > h {
        return None;
    }
    let flags = descriptor[9];
    let local = table(bytes, &mut pos, flags)?;
    let palette = if local.is_empty() { global } else { local };
    let min = *bytes.get(pos)? as usize;
    if palette.is_empty() || min < 2 || min > 8 {
        return None;
    }
    let mut starts = Vec::with_capacity(height);
    let order = [(0usize, 8usize), (4, 8), (2, 4), (1, 2), (0, 1)];
    let passes = if flags & 64 != 0 { &order[..4] } else { &order[4..] };
    for &(start, step) in passes {
        let mut y = start;
        while y < height {
            starts.push((top + y) * w + left);
            y += step;
        }
    }
    let frame = Frame {
        palette,
        transparent,
        width,
        starts,
    };
    let mut bits = Bits {
        data: bytes,
        pos: pos + 1,
        left: 0,
        bits: 0,
        count: 0,
    };
    let mut pixels = vec![0u8; 4 * w * h];
    lzw(&mut bits, min, &frame, &mut pixels)?;
    Some(Image { w, h, pixels })
}
